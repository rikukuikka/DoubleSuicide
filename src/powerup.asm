; =============================================================================
; powerup.asm — Power-ups: shield, coin, bomb, split laser and shoe
; =============================================================================
; A power-up is drawn with a 2x2 block of 8x8 background tiles (16x16 px,
; the size of a corridor and of the sprites), not with a sprite: in Screen 2
; every pixel row of a tile has its own foreground/background color pair, so
; the icon can be far more colorful than a one-color sprite, and it never
; counts against the 4-sprites-per-scanline limit (README gotcha 17).
;
; The tiles are only drawn in the name table; collision (IS_WALL) reads the
; MAZE data in ROM, so a power-up never blocks anything.
;
; Placement: a random tile-aligned spot where all four tiles of the 2x2
; block are floor in MAZE (columns 1-29, rows 1-19, so never in a portal
; opening). Corridors are two tiles wide, so the icon fills the corridor
; and a player walking along it covers the icon exactly. Not within
; PWR_MIN_PLAYER_DIST of a player.
;
; Life cycle (PWR_TIMER counts logic ticks, 60 per second):
;   not on the field: PWR_TIMER counts down the delay to the next spawn;
;                     at 0 a spot is searched every tick until one is found
;   on the field:     PWR_TIMER counts down its lifetime; the icon blinks
;                     for the last PWR_BLINK_TIME ticks and then disappears
;   picked up:        the type's effect (PWR_APPLY) and a new spawn delay
;
; Types: each spawn rolls the type from PWR_TYPE_TABLE (PWR_ROLL_TYPE). A
; type's chance is its weight divided by the sum of all weights, so the
; weights only matter relative to each other (with a total of 100 they read
; as percentages). Type n uses tiles PWR_TILE_BASE + 4n .. +4n+3.
; The roll adapts (PWR_ADAPT): a shield, split laser or shoe that every
; player still in the game (lives left) already has becomes a coin.
;   PWR_T_SHIELD  shield (below)
;   PWR_T_COIN    PWR_COIN_POINTS points for the player who picks it up
;   PWR_T_BOMB    destroys every enemy on the field (Wizard included, and
;                 all enemy bullets), each enemy's points to the player who picks
;                 it up, and flashes the background white (DRAW_FLASH)
;   PWR_T_LASER   split laser until the player dies: the player's shots are
;                 green and split in two at the first junction
;                 (BULLET_SPLIT, bullet.asm)
;   PWR_T_SHOE    the player moves at SHOE_SPEED instead of SPEED until they
;                 die (P1_SPEED/P2_SPEED, read by UPDATE_PLAYERS)
;
; Shield: SHIELD_ON stays on, with no time limit, until the player is hit.
; The first enemy contact (CHECK_PLAYER_DEATH, player.asm) or enemy/tank/
; Wizard bullet (CHECK_ENEMY_BULLET_PLAYER_HIT, enemy.asm) is absorbed and
; starts SHIELD_BREAK_TIME (SHIELD_HIT): for those 2 s the shield still
; protects, then it is gone. The player sprite flashes white
; (SHIELD_SPRITE_COLOR): slowly while the shield is on, fast while it breaks.
; Picking up another shield restores SHIELD_ON.
;
; VDP writes happen only in DRAW_POWERUP (start of MAINLOOP): the logic
; only changes PWR_ACTIVE/PWR_TIMER, and DRAW_POWERUP compares what should
; be visible with what is in the name table (PWR_SHOWN).

; Tiles: after the radar border tiles 41-44 (hud.asm), 4 per type in the
; order TL, TR, BL, BR — shield 45-48, coin 49-52
PWR_TILE_BASE       EQU 45

; Timings in logic ticks (60/s on both PAL and NTSC)
PWR_FIRST_DELAY     EQU 600     ; first power-up 10 s after the game starts
PWR_DELAY_MIN       EQU 480     ; next one 8 s + RAND*2 ticks (8-16.5 s) later
PWR_LIFETIME        EQU 600     ; stays 10 s on the field
PWR_BLINK_TIME      EQU 120     ; ...blinking for the last 2 s
SHIELD_ON           EQU 0xFF    ; P1_SHIELD/P2_SHIELD: shield on, waits for a hit
SHIELD_BREAK_TIME   EQU 120     ; after a hit: still protects, flashes fast 2 s, then gone
SHIELD_SPRITE_COLOR EQU 15      ; white

PWR_MIN_PLAYER_DIST EQU 32      ; px, no spawning this close to a player
PWR_SPAWN_TRIES     EQU 8       ; random spots tried per tick

; RAM
PWR_ACTIVE      EQU 0xC0B8      ; 1 = a power-up is on the field (can be picked up)
PWR_SHOWN       EQU 0xC0B9      ; 1 = its tiles are in the name table right now
PWR_TIMER       EQU 0xC0BA      ; 2 bytes: spawn delay / remaining lifetime
PWR_NAMEADDR    EQU 0xC0BC      ; 2 bytes: VRAM name table address of the top-left tile
PWR_X           EQU 0xC0BE      ; pixel X of the top-left corner
PWR_Y           EQU 0xC0BF      ; pixel Y
P1_SHIELD       EQU 0xC0C0      ; 0 = no shield, SHIELD_ON = on, 1-SHIELD_BREAK_TIME =
P2_SHIELD       EQU 0xC0C1      ;   hit, ticks left until it's gone (still protects)
PWR_TYPE        EQU 0xC0C2      ; PWR_T_* of the power-up on the field
FLASH_TIMER     EQU 0xC0C3      ; frames left of the bomb's background flash (DRAW_FLASH)
P1_LASER        EQU 0xC0C4      ; 1 = split laser on (until the player dies), 0 = off
P2_LASER        EQU 0xC0C5      ;   (cleared where the death timer starts)
P1_SPEED        EQU 0xC0C6      ; pixels per tick: SPEED, or SHOE_SPEED with the shoe
P2_SPEED        EQU 0xC0C7      ;   (reset to SPEED where the death timer starts)

; Bomb flash: frames, and the backdrop colors (VDP R#7; the floor's
; background color 0 is transparent and shows the backdrop)
FLASH_FRAMES         EQU 12      ; red 4, black 3, white 3, then black (see DRAW_FLASH)
BACKDROP_BLACK       EQU 0x01
BACKDROP_FLASH_RED   EQU 0x08    ; red
BACKDROP_FLASH_WHITE EQU 0x0F    ; white

; Icon tile data (PWR_SHIELD_PATS/_COLS/_END etc.), generated by `make tiles`
; from the TinySprite drawings in art/powerups.txt
    INCLUDE "src/powerup_tiles.asm"

; =============================================================================
; Power-up types. To add one: give it the next PWR_T_* number, add a
; PWR_TYPE_ENTRY line in the same order (weight, its tile data from
; powerup_tiles.asm) and its effect in PWR_APPLY.
; =============================================================================
PWR_T_SHIELD        EQU 0
PWR_T_COIN          EQU 1
PWR_T_BOMB          EQU 2
PWR_T_LASER         EQU 3
PWR_T_SHOE          EQU 4

PWR_COIN_POINTS     EQU 10      ; (fixed in ADD_SCORE_10_P1/P2, hud.asm)

; PWR_TYPE_ENTRY weight, tile data — 3 bytes per type; also sums the weights
; (PWR_WEIGHT_TOTAL) and counts the types (PWR_NUM_TYPES) at assembly time
PWR_WEIGHT_TOTAL = 0
PWR_NUM_TYPES = 0
    MACRO PWR_TYPE_ENTRY weight, pats
        DB  weight
        DW  pats
PWR_WEIGHT_TOTAL = PWR_WEIGHT_TOTAL + weight
PWR_NUM_TYPES = PWR_NUM_TYPES + 1
    ENDM

PWR_TYPE_TABLE:                             ; weight  (chance with total 100)
    PWR_TYPE_ENTRY 15, PWR_SHIELD_PATS      ; PWR_T_SHIELD  15 %
    PWR_TYPE_ENTRY 50, PWR_COIN_PATS        ; PWR_T_COIN    50 %
    PWR_TYPE_ENTRY 5, PWR_BOMB_PATS         ; PWR_T_BOMB     5 %
    PWR_TYPE_ENTRY 10, PWR_SPLIT_LASER_PATS ; PWR_T_LASER   10 %
    PWR_TYPE_ENTRY 20, PWR_SHOE_PATS        ; PWR_T_SHOE    20 %

    ASSERT  PWR_WEIGHT_TOTAL >= 1 && PWR_WEIGHT_TOTAL <= 255
    ASSERT  PWR_TILE_BASE + 4*PWR_NUM_TYPES <= 256
; RAND values at or above this are rolled again, so every weight unit is
; equally likely (no modulo bias)
PWR_ROLL_LIMIT      EQU (256 / PWR_WEIGHT_TOTAL) * PWR_WEIGHT_TOTAL

; =============================================================================
; INIT_POWERUPS — load the tiles into all three banks and reset the state.
; Called from INIT after TITLE_SCREEN (which uses its own tiles) and after
; INIT_ENEMIES (which seeds RAND).
; =============================================================================
INIT_POWERUPS:
    LD      HL, 0x0000 : CALL .load_bank
    LD      HL, 0x0800 : CALL .load_bank
    LD      HL, 0x1000 : CALL .load_bank
    XOR     A
    LD      (PWR_ACTIVE), A
    LD      (PWR_SHOWN), A
    LD      (P1_SHIELD), A
    LD      (P2_SHIELD), A
    LD      (FLASH_TIMER), A
    LD      (P1_LASER), A
    LD      (P2_LASER), A
    LD      A, SPEED
    LD      (P1_SPEED), A
    LD      (P2_SPEED), A
    LD      HL, PWR_FIRST_DELAY
    LD      (PWR_TIMER), HL
    RET

; HL = pattern table base of one bank; the color table is 0x2000 higher.
; Every type's tile data is 32 pattern bytes followed by 32 color bytes.
.load_bank:
    LD      DE, PWR_TILE_BASE*8 : ADD HL, DE    ; HL = first type's tiles
    LD      IX, PWR_TYPE_TABLE
    LD      B, PWR_NUM_TYPES
.lb_type:
    PUSH    BC
    PUSH    HL
    LD      E, (IX+1) : LD D, (IX+2)            ; DE = tile data
    PUSH    DE
    LD      BC, 32 : CALL VDP_WRITE_BLOCK       ; patterns
    POP     DE
    LD      HL, 32 : ADD HL, DE : EX DE, HL     ; DE = colors
    POP     HL : PUSH HL
    LD      BC, 0x2000 : ADD HL, BC
    LD      BC, 32 : CALL VDP_WRITE_BLOCK       ; colors
    POP     HL
    LD      DE, 32 : ADD HL, DE                 ; next type's 4 tiles
    LD      DE, 3 : ADD IX, DE
    POP     BC
    DJNZ    .lb_type
    RET

; =============================================================================
; PWR_ROLL_TYPE — pick a type by weight. Output: A = PWR_T_*.
; =============================================================================
PWR_ROLL_TYPE:
.reroll:
    CALL    RAND
    CP      PWR_ROLL_LIMIT & 0xFF
    IF PWR_ROLL_LIMIT < 256
        JR      NC, .reroll                     ; (a limit of 256 means never)
    ENDIF
.mod:
    CP      PWR_WEIGHT_TOTAL : JR C, .pick      ; A = 0 .. total-1
    SUB     PWR_WEIGHT_TOTAL : JR .mod
.pick:
    LD      HL, PWR_TYPE_TABLE
    LD      C, 0                                ; type number
.walk:
    SUB     (HL) : JR C, .found                 ; A falls into this type's weight
    INC     HL : INC HL : INC HL
    INC     C
    JR      .walk
.found:
    LD      A, C
    RET

; =============================================================================
; PWR_ADAPT — a rolled shield, split laser or shoe that every player still in
; the game (lives left) already has is turned into a coin. A breaking shield
; doesn't count as having one, and a dead player waiting to respawn has
; already lost theirs. Input/output: A = PWR_T_*.
; =============================================================================
PWR_ADAPT:
    LD      C, A
    ; HL = the type's P1 variable (the P2 one follows it), D = "has it" value
    LD      HL, P1_SHIELD : LD D, SHIELD_ON
    CP      PWR_T_SHIELD : JR Z, .check
    LD      HL, P1_LASER : LD D, 1
    CP      PWR_T_LASER : JR Z, .check
    LD      HL, P1_SPEED : LD D, SHOE_SPEED
    CP      PWR_T_SHOE : RET NZ                 ; coin, bomb: always as rolled
.check:
    LD      A, (P1_LIVES) : OR A : JR Z, .p2    ; P1 out of the game
    LD      A, (HL) : CP D : JR NZ, .keep       ; P1 doesn't have it
.p2:
    INC     HL
    LD      A, (P2_LIVES) : OR A : JR Z, .coin  ; P2 out (or single player)
    LD      A, (HL) : CP D : JR NZ, .keep       ; P2 doesn't have it
.coin:
    LD      A, PWR_T_COIN
    RET
.keep:
    LD      A, C
    RET

; =============================================================================
; UPDATE_POWERUPS — one logic tick: shield timers, spawning, pickup, expiry
; =============================================================================
UPDATE_POWERUPS:
    ; Shield break timers (SHIELD_ON doesn't count down)
    LD      HL, P1_SHIELD : CALL SHIELD_TICK
    LD      HL, P2_SHIELD : CALL SHIELD_TICK
    LD      A, (PWR_ACTIVE) : OR A : JR NZ, .on_field

    ; --- Nothing on the field: spawn delay ---
    LD      HL, (PWR_TIMER) : LD A, H : OR L : JR Z, .try_spawn
    DEC     HL : LD (PWR_TIMER), HL
    RET
.try_spawn:
    LD      A, (PWR_SHOWN) : OR A : RET NZ      ; old icon not erased yet
    CALL    PWR_PICK_SPOT : RET NZ              ; no spot this tick, try again next
    CALL    PWR_ROLL_TYPE : CALL PWR_ADAPT : LD (PWR_TYPE), A
    LD      A, 1 : LD (PWR_ACTIVE), A
    LD      HL, PWR_LIFETIME : LD (PWR_TIMER), HL
    RET

    ; --- On the field: lifetime and pickup ---
.on_field:
    LD      HL, (PWR_TIMER) : DEC HL : LD (PWR_TIMER), HL
    LD      A, H : OR L : JR Z, PWR_REMOVE      ; expired

    ; P1
    LD      A, (P1_DEAD_TMR) : OR A : JR NZ, .p2
    LD      A, (P1_LIVES)    : OR A : JR Z, .p2
    LD      A, (P1_X) : LD B, A
    LD      A, (P1_Y) : LD C, A
    CALL    PWR_TOUCHES : JR NZ, .p2
    LD      E, 0                                ; P1
    JR      .picked
.p2:
    LD      A, (P2_DEAD_TMR) : OR A : RET NZ
    LD      A, (P2_LIVES)    : OR A : RET Z
    LD      A, (P2_X) : LD B, A
    LD      A, (P2_Y) : LD C, A
    CALL    PWR_TOUCHES : RET NZ
    LD      E, 1                                ; P2
.picked:
    CALL    PWR_APPLY
    ; fall through

; PWR_REMOVE — take the power-up off the field and start a new spawn delay
; (DRAW_POWERUP erases the tiles on the next frame)
PWR_REMOVE:
    XOR     A : LD (PWR_ACTIVE), A
    CALL    RAND
    LD      L, A : LD H, 0 : ADD HL, HL         ; 0-510
    LD      DE, PWR_DELAY_MIN : ADD HL, DE
    LD      (PWR_TIMER), HL
    RET

; PWR_APPLY — the picked-up power-up's effect. Input: E = player (0 = P1, 1 = P2).
PWR_APPLY:
    LD      A, (PWR_TYPE)
    CP      PWR_T_COIN : JR Z, .coin
    CP      PWR_T_BOMB : JR Z, PWR_BOMB
    CP      PWR_T_LASER : JR Z, .laser
    CP      PWR_T_SHOE : JR Z, .shoe
    ; PWR_T_SHIELD
    LD      HL, P1_SHIELD : LD D, 0 : ADD HL, DE    ; P2_SHIELD follows P1_SHIELD
    LD      (HL), SHIELD_ON
    JP      SFX_POWERUP
.laser:
    LD      HL, P1_LASER : LD D, 0 : ADD HL, DE     ; P2_LASER follows P1_LASER
    LD      (HL), 1
    JP      SFX_POWERUP
.shoe:
    LD      HL, P1_SPEED : LD D, 0 : ADD HL, DE     ; P2_SPEED follows P1_SPEED
    LD      (HL), SHOE_SPEED
    JP      SFX_POWERUP
.coin:
    LD      A, E : OR A : JR NZ, .coin_p2
    CALL    ADD_SCORE_10_P1
    JP      SFX_COIN
.coin_p2:
    CALL    ADD_SCORE_10_P2
    JP      SFX_COIN

; PWR_BOMB — destroy every active enemy (an explosion where there's a free
; explosion slot, the enemy's points (ENEMY_POINTS) to player E) and every enemy bullet, and
; start the background flash. Kills the Wizard too, so a boss level ends.
PWR_BOMB:
    LD      IX, ENEMIES
    LD      B, MAX_ENEMIES
.enemy:
    LD      A, (IX+4) : OR A : JR Z, .next
    LD      (IX+4), 0                           ; destroyed
    PUSH    BC : PUSH DE
    LD      B, (IX+0) : LD C, (IX+1)
    CALL    START_EXPLOSION                     ; only 2 slots, the rest just vanish
    POP     DE : PUSH DE
    LD      A, E : OR A
    LD      A, (IX+3)                           ; enemy type (LD keeps the flags)
    JR      NZ, .score_p2
    CALL    ADD_ENEMY_SCORE_P1 : JR .scored
.score_p2:
    CALL    ADD_ENEMY_SCORE_P2
.scored:
    POP     DE : POP BC
.next:
    PUSH    DE
    LD      DE, ENEMY_SIZE : ADD IX, DE
    POP     DE
    DJNZ    .enemy
    ; Enemy and tank bullets (adjacent tables) and the Wizard's bullet
    LD      HL, ENEMY_BULLETS
    LD      B, MAX_ENEMIES*ENEMY_BULLET_SIZE + 2*ENEMY_BULLET_SIZE
.clr:
    LD      (HL), 0 : INC HL : DJNZ .clr
    ASSERT  TANK_BULLETS == ENEMY_BULLETS + MAX_ENEMIES*ENEMY_BULLET_SIZE
    XOR     A : LD (WIZARD_BULLET+3), A         ; inactive
    LD      A, FLASH_FRAMES : LD (FLASH_TIMER), A
    JP      SFX_ENEMY_DIE

; SHIELD_TICK — HL = P1_SHIELD/P2_SHIELD: count a broken shield down
SHIELD_TICK:
    LD      A, (HL) : OR A : RET Z              ; no shield
    INC     A : RET Z                           ; SHIELD_ON: waits for a hit
    DEC     (HL)
    RET

; PWR_TOUCHES — does a player at B=X, C=Y (sprite top-left) touch the icon?
; Both are 16x16 boxes: the distances between their top-left corners must
; be under 8 px on both axes, so the player has to be mostly on top of the
; icon. Output: Z = touches.
PWR_TOUCHES:
    LD      A, (PWR_X) : LD D, A
    LD      A, B : SUB D                ; X distance (|dx| <= 248, see below)
    JP      P, .xp
    NEG
.xp:
    CP      8 : JR NC, .no
    LD      A, (PWR_Y) : LD D, A
    LD      A, C : SUB D                ; Y distance
    JP      P, .yp
    NEG
.yp:
    CP      8 : JR NC, .no
    XOR     A                           ; Z
    RET
.no:
    OR      1                           ; NZ
    RET
; (Coordinates are 0-248, so a real distance of 128-248 wraps to a signed
; value whose magnitude is still >= 8: no false hits, same as CHECK_PLAYER_DEATH.)

; =============================================================================
; PWR_PICK_SPOT — try PWR_SPAWN_TRIES random spots for the power-up.
; A spot is column c (1-29) and row r (1-19) where MAZE has floor at
; (c,r) (c+1,r) (c,r+1) (c+1,r+1), and which is at least
; PWR_MIN_PLAYER_DIST px away from both players on some axis.
; Output: Z = found (PWR_X, PWR_Y, PWR_NAMEADDR set), NZ = not found.
; =============================================================================
PWR_PICK_SPOT:
    LD      B, PWR_SPAWN_TRIES
.try:
    PUSH    BC
    CALL    RAND : AND 31               ; column
    CP      1 : JR C, .fail
    CP      30 : JR NC, .fail
    LD      C, A
    CALL    RAND : AND 31               ; row
    CP      1 : JR C, .fail
    CP      20 : JR NC, .fail
    LD      E, A
    ADD     A, A : ADD A, A : ADD A, A
    LD      B, A                        ; B = Y = row*8 (loop counter is on the stack)
    ; HL = row*32 + column = offset in MAZE and in the name table
    LD      L, E : LD H, 0
    ADD     HL, HL : ADD HL, HL : ADD HL, HL : ADD HL, HL : ADD HL, HL
    LD      A, L : OR C : LD L, A       ; column < 32, low 5 bits were 0
    PUSH    HL
    LD      DE, MAZE : ADD HL, DE
    LD      A, (HL) : INC HL : OR (HL)  ; top row of the 2x2 block
    JR      NZ, .fail_pop
    LD      DE, 31 : ADD HL, DE         ; (c, r+1)
    LD      A, (HL) : INC HL : OR (HL)
    JR      NZ, .fail_pop
    ; Pixel coordinates: D = X, E = Y
    LD      E, B
    LD      A, C : ADD A, A : ADD A, A : ADD A, A : LD D, A
    ; Not too close to either player still in the game (lives left; P2 has
    ; none in single player, so its start spot doesn't block spots)
    LD      A, (P1_LIVES) : OR A : JR Z, .p1_out
    LD      A, (P1_X) : LD B, A
    LD      A, (P1_Y) : LD C, A
    CALL    .near : JR Z, .fail_pop
.p1_out:
    LD      A, (P2_LIVES) : OR A : JR Z, .p2_out
    LD      A, (P2_X) : LD B, A
    LD      A, (P2_Y) : LD C, A
    CALL    .near : JR Z, .fail_pop
.p2_out:
    ; Found
    LD      A, D : LD (PWR_X), A
    LD      A, E : LD (PWR_Y), A
    POP     HL
    LD      DE, VRAM_NAMETABLE : ADD HL, DE
    LD      (PWR_NAMEADDR), HL
    POP     BC
    XOR     A                           ; Z = found
    RET
.fail_pop:
    POP     HL
.fail:
    POP     BC
    DEC     B : JP NZ, .try             ; (DJNZ doesn't reach)
    OR      1                           ; NZ = not found
    RET

; Z if the player at B=X, C=Y is within PWR_MIN_PLAYER_DIST of D=X, E=Y on
; both axes. Preserves BC, DE, HL.
.near:
    LD      A, B : SUB D
    JP      P, .nx
    NEG
.nx:
    CP      PWR_MIN_PLAYER_DIST : JR NC, .far
    LD      A, C : SUB E
    JP      P, .ny
    NEG
.ny:
    CP      PWR_MIN_PLAYER_DIST : JR NC, .far
    XOR     A
    RET
.far:
    OR      1
    RET

; =============================================================================
; DRAW_POWERUP — draw or erase the icon (start of MAINLOOP, right after vblank).
; Writes to VRAM only when the wanted state differs from PWR_SHOWN.
; =============================================================================
DRAW_POWERUP:
    ; Wanted state in B: 1 = icon visible, 0 = floor
    LD      B, 0
    LD      A, (PWR_ACTIVE) : OR A : JR Z, .want
    LD      HL, (PWR_TIMER)
    LD      A, H : OR A : JR NZ, .on            ; >= 256 ticks left
    LD      A, L : CP PWR_BLINK_TIME : JR NC, .on
    AND     8 : JR Z, .want                     ; blinking: off 8 ticks, on 8
.on:
    INC     B
.want:
    LD      A, (PWR_SHOWN) : CP B : RET Z
    LD      A, B : LD (PWR_SHOWN), A
    ; Tiles to write: D = top-left (top-right = D+1, bottom = D+2/D+3), 0 = floor
    LD      D, 0
    LD      A, B : OR A : JR Z, .write
    LD      A, (PWR_TYPE) : ADD A, A : ADD A, A
    ADD     A, PWR_TILE_BASE : LD D, A          ; this type's first tile
.write:
    LD      HL, (PWR_NAMEADDR) : CALL VDP_SETW
    CALL    .pair
    LD      A, L : ADD A, 32 : LD L, A          ; next name table row
    LD      A, H : ADC A, 0 : LD H, A
    CALL    VDP_SETW
    LD      A, D : OR A : JR Z, .pair           ; erasing: floor again
    INC     D : INC D                           ; bottom-left = top-left + 2
; .pair — write tile D and the next one (both 0 when D = 0)
.pair:
    LD      A, D : OUT (VDP_DATA), A
    CALL    VDP_DLY
    OR      A : JR Z, .p0
    INC     A
.p0:
    OUT     (VDP_DATA), A
    RET

; =============================================================================
; DRAW_FLASH — the bomb's flash: a double flash of the backdrop color
; (VDP R#7): white for timer values 11-8 and 4-2, black otherwise. Everything drawn with
; background color 0 (the floor, the gaps in the walls) shows the backdrop;
; the HUD and the power-up tiles use black (1) and stay black. Counts real
; frames (it's called from the draw part of MAINLOOP).
; =============================================================================
DRAW_FLASH:
    LD      A, (FLASH_TIMER) : OR A : RET Z
    DEC     A : LD (FLASH_TIMER), A
    CP      8 : JR NC, .white
    CP      5 : JR NC, .black
    CP      2 : JR NC, .red
.black:
    LD      A, BACKDROP_BLACK : JR .set         ; also the last frame (timer 0)
.white:
    LD      A, BACKDROP_FLASH_WHITE : JR .set
.red:
    LD      A, BACKDROP_FLASH_RED
.set:
    OUT     (VDP_REG), A
    LD      A, 0x87 : OUT (VDP_REG), A          ; register 7
    RET

; =============================================================================
; SHIELD_COLOR — sprite color for a player: A = C (the player's own color)
; without a shield; with SHIELD_ON it flashes slowly between C and
; SHIELD_SPRITE_COLOR, and fast while a hit shield runs out.
; Input: HL = P1_SHIELD / P2_SHIELD, C = own color.
; =============================================================================
SHIELD_COLOR:
    LD      A, (HL) : OR A : JR Z, .own
    INC     A : JR Z, .slow                     ; SHIELD_ON
    LD      A, (FRAME_CTR) : AND 2 : JR .pick
.slow:
    LD      A, (FRAME_CTR) : AND 8
.pick:
    JR      Z, .own
    LD      A, SHIELD_SPRITE_COLOR
    RET
.own:
    LD      A, C
    RET

; =============================================================================
; SHIELD_HIT — an enemy or a bullet hits a player; does the shield protect?
; Input: HL = P1_SHIELD / P2_SHIELD.
; Output: Z = no shield (the player gets hurt), NZ = protected. The first
; hit on a SHIELD_ON shield starts SHIELD_BREAK_TIME (with the metallic
; clang); while that runs, further hits do nothing.
; Preserves BC, DE, HL.
; =============================================================================
SHIELD_HIT:
    LD      A, (HL) : OR A : RET Z
    INC     A : JR NZ, .prot                    ; already breaking
    LD      (HL), SHIELD_BREAK_TIME
    CALL    SFX_TANK_HIT
.prot:
    OR      1
    RET
