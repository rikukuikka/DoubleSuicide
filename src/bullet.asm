; =============================================================================
; bullet.asm — Bullets
; =============================================================================
;
; Data structure (8 bytes per bullet, in RAM):
;   offset 0: X
;   offset 1: Y
;   offset 2: direction (DIR_*)
;   offset 3: owner (0=P1, 1=P2)
;   offset 4: active (1=yes)
;   offset 5: fire cooldown (logic ticks left until the player may fire again;
;             only used in BULLETS)
;   offset 6: split state (split laser, BULLET_SPLIT): 0 = doesn't split,
;             1 = splits at the next junction, 2 = fired, armed next tick
;   offset 7: sprite color
;
; One bullet per player (BULLETS), plus one split laser bullet per player
; (SPLIT_BULLETS) that only BULLET_SPLIT starts.

BULLET_SIZE     EQU 8
BULLET_SPEED    EQU 4
BULLET_COLOR    EQU 15          ; white
FIRE_COOLDOWN   EQU 25          ; logic ticks (60/s on PAL and NTSC) from one
                                ; shot to the next, so holding fire doesn't
                                ; give a constant stream of bullets

BULLETS         EQU 0xC050      ; 2*8=16 bytes in RAM
SPLIT_BULLETS   EQU 0xC0C8      ; 2*8=16 bytes in RAM (0xC0C8-0xC0D7)
LASER_BULLET_COLOR EQU 3        ; light green: a split laser shot

; Bullet sprite patterns (pattern 8 and 9)
BULLET_PATS:
    ; 16x16 bullet (pattern 12 = offset 96), small dot in the middle
    ; Right/left
    DB $00,$00,$00,$00,$00,$00,$00,$03
    DB $03,$00,$00,$00,$00,$00,$00,$00
    DB $00,$00,$00,$00,$00,$00,$00,$C0
    DB $C0,$00,$00,$00,$00,$00,$00,$00
    ; Up/down
    DB $00,$00,$00,$00,$00,$00,$01,$01
    DB $01,$01,$00,$00,$00,$00,$00,$00
    DB $00,$00,$00,$00,$00,$00,$80,$80
    DB $80,$80,$00,$00,$00,$00,$00,$00

    ; Explosion 1
    DB $00,$00,$00,$00,$00,$01,$02,$01
    DB $05,$01,$01,$02,$00,$00,$00,$00
    DB $00,$00,$00,$00,$40,$00,$50,$A0
    DB $C0,$50,$80,$20,$80,$00,$00,$00
    ; Explosion 2
    DB $00,$01,$0A,$05,$13,$14,$29,$03
    DB $25,$53,$06,$29,$02,$08,$02,$00
    DB $00,$20,$48,$40,$10,$E4,$B0,$EA
    DB $D0,$F2,$AC,$E4,$12,$A4,$48,$00
BULLET_PATS_END:

    ALIGN   4
BULLET_DIR_PAT:
    DB 48, 48, 52, 52   ; DIR_RIGHT=0, DIR_LEFT=1, DIR_UP=2, DIR_DOWN=3

; =============================================================================
; INIT_BULLETS — initialize bullets
; =============================================================================
INIT_BULLETS:
    ; Load sprite patterns (starting at pattern 8 = offset 8*8=64)
    LD      HL, VRAM_SPRITE_PAT + 384 : CALL VDP_SETW  ; 16x16: player 256 + Robot 128
    LD      HL, BULLET_PATS
    LD      B, BULLET_PATS_END - BULLET_PATS
.pp:LD      A, (HL) : OUT (VDP_DATA), A : INC HL : DJNZ .pp

    ; Clear both bullets and both split bullets
    LD      HL, BULLETS
    LD      B, BULLET_SIZE * 2
.clr:XOR    A : LD (HL), A : INC HL : DJNZ .clr
    LD      HL, SPLIT_BULLETS
    LD      B, BULLET_SIZE * 2
.clr2:XOR   A : LD (HL), A : INC HL : DJNZ .clr2

    RET

; =============================================================================
; TRY_FIRE — try to fire if the fire button is held and the bullet isn't active
; Input: B = owner (0=P1, 1=P2)
; =============================================================================
TRY_FIRE:
    ; Compute the bullet's RAM address
    LD      HL, BULLETS
    LD      A, B : OR A : JR Z, .got_addr
    LD      A, L : ADD A, BULLET_SIZE : LD L, A
.got_addr:
    ; Already active? If so, don't fire (the sound only plays for a new bullet)
    LD      A, B : ADD A, 4 : LD C, A   ; offset 4 = active
    PUSH    HL
    LD      A, L : ADD A, 4 : LD L, A
    LD      A, (HL)
    POP     HL
    OR      A : RET NZ      ; already active
    ; Still cooling down from the previous shot?
    PUSH    HL
    LD      A, L : ADD A, 5 : LD L, A
    LD      A, (HL) : OR A : JR NZ, .cooling
    LD      (HL), FIRE_COOLDOWN         ; fires now: start the cooldown
    POP     HL

    ; Read the player's position and direction
    LD      A, B : OR A : JR NZ, .p2_data
    ; P1
    LD      A, (P1_X) : LD (HL), A     ; X
    INC     HL
    LD      A, (P1_Y) : LD (HL), A     ; Y
    INC     HL
    LD      A, (P1_DIR) : LD (HL), A   ; direction
    JR      .set_owner
.p2_data:
    LD      A, (P2_X) : LD (HL), A
    INC     HL
    LD      A, (P2_Y) : LD (HL), A
    INC     HL
    LD      A, (P2_DIR) : LD (HL), A
.set_owner:
    INC     HL
    LD      A, B : LD (HL), A          ; owner
    INC     HL
    LD      A, 1 : LD (HL), A          ; active = 1
    INC     HL                         ; offset 5: cooldown, already set
    INC     HL
    ; Split laser: offset 6 = 2 (splits at the first junction), green color
    CALL    LASER_ON                    ; Z = no laser (B = owner)
    LD      A, 0 : LD C, BULLET_COLOR : JR Z, .no_laser
    LD      A, 2 : LD C, LASER_BULLET_COLOR
.no_laser:
    LD      (HL), A                     ; offset 6: split state
    INC     HL
    LD      (HL), C                     ; offset 7: color
    CALL    SFX_SHOOT
    RET
.cooling:
    POP     HL
    RET

; =============================================================================
; UPDATE_BULLET — move a single bullet (HL = bullet data)
; =============================================================================
UPDATE_BULLET:
    ; Active?
    PUSH    HL
    LD      A, L : ADD A, 4 : LD L, A
    LD      A, (HL)
    POP     HL
    OR      A : RET Z

    ; Get the direction
    PUSH    HL
    LD      A, L : ADD A, 2 : LD L, A
    LD      A, (HL)
    POP     HL
    LD      D, A            ; D = direction

    ; Move according to direction
    CP      DIR_UP : JR NZ, .nu
    LD      A, (HL) : LD B, A          ; X → B
    PUSH    HL : INC HL : LD A, (HL) : POP HL  ; Y
    SUB     BULLET_SPEED
    JR      C, .deactivate
    CP      8 : JR C, .deactivate
    PUSH    HL : INC HL : LD (HL), A : POP HL
    JR      .check_hit
.nu:CP      DIR_DOWN : JR NZ, .nd
    LD      A, (HL) : LD B, A
    PUSH    HL : INC HL : LD A, (HL) : POP HL
    ADD     A, BULLET_SPEED
    CP      176 : JR NC, .deactivate
    PUSH    HL : INC HL : LD (HL), A : POP HL
    JR      .check_hit
.nd:CP      DIR_LEFT : JR NZ, .nl
    LD      A, (HL)
    SUB     BULLET_SPEED
    JR      C, .deactivate
    LD      (HL), A
    JR      .check_hit
.nl:; DIR_RIGHT
    LD      A, (HL)
    ADD     A, BULLET_SPEED
    CP      241 : JR NC, .deactivate
    LD      (HL), A

.check_hit:
    ; Check for wall collision — 16x16 sprite's center point (X+8, Y+8)
    LD      A, (HL) : ADD A, 8 : LD B, A        ; B = X + 8
    PUSH    HL : INC HL : LD A, (HL) : POP HL
    ADD     A, 8 : LD C, A                       ; C = Y + 8
    CALL    IS_WALL
    JR      NZ, .deactivate

    ; Split laser: split at the first junction
    CALL    BULLET_SPLIT

    ; Check for collision with enemies
    CALL    CHECK_BULLET_HIT
    RET

.deactivate:
    PUSH    HL
    LD      A, L : ADD A, 4 : LD L, A
    XOR     A : LD (HL), A
    POP     HL
    RET

; =============================================================================
; CHECK_BULLET_HIT — check whether a bullet hits an enemy
; Input: HL = bullet data
; =============================================================================
CHECK_BULLET_HIT:
    ; Read the bullet's position
    LD      A, (HL) : LD D, A          ; D = bullet X
    PUSH    HL : INC HL : LD A, (HL) : POP HL
    LD      E, A                        ; E = bullet Y

    ; Go through all enemies
    PUSH    HL
    LD      HL, ENEMIES
    LD      B, MAX_ENEMIES
.eloop:
    PUSH    BC : PUSH HL

    ; Active?
    PUSH    HL
    LD      A, L : ADD A, 4 : LD L, A
    LD      A, (HL)
    POP     HL
    OR      A : JR Z, .enext

    ; Distance check — centered hitboxes: bullet 4x4 (half 2) +
    ; enemy 6x6 (half 3) = threshold 5 (for the anchor-point difference;
    ; the sprite offsets cancel out since both are 16x16 from the top-left corner)
    LD      A, (HL) : SUB D   ; enemy X - bullet X
    JP      P, .ex_pos
    NEG
.ex_pos:
    CP      5 : JR NC, .enext

    PUSH    HL : INC HL : LD A, (HL) : POP HL
    SUB     E                 ; enemy Y - bullet Y
    JP      P, .ey_pos
    NEG
.ey_pos:
    CP      5 : JR NC, .enext

    ; HIT. A Tank survives its first hit: mark it hurt (ENEMY_HITS, drawn in
    ; TANK_HURT_COLOR), play SFX_TANK_HIT and consume the bullet, no
    ; explosion or score.
    PUSH    HL : INC HL : INC HL : INC HL : LD A, (HL) : POP HL  ; type
    CP      ENEMY_TANK : JR NZ, .kill
    LD      A, L : SUB ENEMIES & 0xFF       ; slot * ENEMY_SIZE (8)
    RRCA : RRCA : RRCA                      ; slot number
    ADD     A, ENEMY_HITS & 0xFF
    PUSH    HL
    LD      L, A : LD H, ENEMY_HITS >> 8
    LD      A, (HL) : OR A : JR NZ, .hurt_kill   ; already hurt → dies
    INC     (HL)
    POP     HL
    CALL    SFX_TANK_HIT
    POP     HL : POP BC
    POP     HL              ; HL = bullet address
    LD      A, L : ADD A, 4 : LD L, A
    XOR     A : LD (HL), A  ; deactivate the bullet
    RET
.hurt_kill:
    POP     HL
.kill:
    ; D = enemy type for the score (the bullet X in D isn't needed any
    ; more; START_EXPLOSION and SFX_ENEMY_DIE preserve D)
    PUSH    HL : INC HL : INC HL : INC HL : LD D, (HL) : POP HL
    ; Deactivate the enemy
    PUSH    HL
    LD      A, L : ADD A, 4 : LD L, A
    XOR     A : LD (HL), A
    POP     HL
    ; Start an explosion at the enemy's position
    LD      B, (HL)
    PUSH    HL : INC HL : LD C, (HL) : POP HL
    CALL    START_EXPLOSION
    CALL    SFX_ENEMY_DIE

    ; Deactivate the bullet and add score
    POP     HL : POP     BC
    POP     HL              ; HL = bullet address
    ; Read the owner (offset 3)
    PUSH    HL
    INC     HL : INC HL : INC HL
    LD      B, (HL)         ; B = owner (0=P1, 1=P2)
    POP     HL
    ; Deactivate the bullet (offset 4 = 0)
    PUSH    HL : PUSH BC
    LD      A, L : ADD A, 4 : LD L, A
    XOR     A : LD (HL), A
    POP     BC : POP HL
    ; Score based on owner and enemy type
    LD      A, B : OR A
    LD      A, D            ; enemy type (LD keeps the flags)
    JR      NZ, .sc_p2
    CALL    ADD_ENEMY_SCORE_P1
    RET
.sc_p2:
    CALL    ADD_ENEMY_SCORE_P2
    RET

.enext:
    POP     HL
    LD      A, L : ADD A, ENEMY_SIZE : LD L, A
    POP     BC
    DEC     B : JP NZ, .eloop   ; DJNZ isn't enough (loop >128 bytes)

    POP     HL
    RET

; =============================================================================
; UPDATE_BULLETS — update both bullets and check the fire buttons
; =============================================================================
UPDATE_BULLETS:
    ; Count down the fire cooldowns (offset 5)
    LD      HL, BULLETS + 5 : CALL .cool_down
    LD      HL, BULLETS + BULLET_SIZE + 5 : CALL .cool_down

    ; P1 fire?
    LD      A, (P1_INPUT) : AND IN_FIRE : JR Z, .no_p1_fire
    LD      B, 0 : CALL TRY_FIRE
.no_p1_fire:

    ; P2 fire?
    LD      A, (P2_INPUT) : AND IN_FIRE : JR Z, .no_p2_fire
    LD      B, 1 : CALL TRY_FIRE
.no_p2_fire:

    ; Move the bullets (the split bullets too: UPDATE_BULLET doesn't care
    ; which table a bullet is in)
    LD      HL, BULLETS : CALL UPDATE_BULLET
    LD      HL, BULLETS + BULLET_SIZE : CALL UPDATE_BULLET
    LD      HL, SPLIT_BULLETS : CALL UPDATE_BULLET
    LD      HL, SPLIT_BULLETS + BULLET_SIZE : CALL UPDATE_BULLET
    RET

.cool_down:
    LD      A, (HL) : OR A : RET Z
    DEC     (HL)
    RET

; =============================================================================
; DRAW_BULLETS — draw the bullets (sprites SPR_PBULLETS, +1) and the split
; laser bullets (SPR_SBULLETS, +1)
; =============================================================================
DRAW_BULLETS:
    LD      HL, BULLETS
    LD      DE, VRAM_SPRITE_ATT + SPR_PBULLETS*4 : CALL .one
    LD      HL, BULLETS + BULLET_SIZE
    LD      DE, VRAM_SPRITE_ATT + (SPR_PBULLETS+1)*4 : CALL .one
    LD      HL, SPLIT_BULLETS
    LD      DE, VRAM_SPRITE_ATT + SPR_SBULLETS*4 : CALL .one
    LD      HL, SPLIT_BULLETS + BULLET_SIZE
    LD      DE, VRAM_SPRITE_ATT + (SPR_SBULLETS+1)*4
; .one — HL = bullet, DE = its sprite attribute address
.one:
    PUSH    HL : POP IX
    EX      DE, HL
    LD      A, (IX+4) : OR A : JP Z, HIDE_SPRITE
    CALL    VDP_SETW
    LD      A, (IX+1) : DEC A : OUT (VDP_DATA), A  ; Y, TMS9918A: Y-1
    LD      A, (IX+0) : OUT (VDP_DATA), A           ; X
    LD      HL, BULLET_DIR_PAT : LD A, (IX+2) : ADD A, L : LD L, A
    LD      A, (HL) : OUT (VDP_DATA), A             ; pattern based on direction
    LD      A, (IX+7) : OUT (VDP_DATA), A           ; color
    RET

; =============================================================================
; LASER_ON — does player B (0 = P1, 1 = P2) have the split laser?
; Output: Z = no. Preserves BC, DE, HL.
; =============================================================================
LASER_ON:
    LD      A, B : OR A
    LD      A, (P1_LASER) : JR Z, .got
    LD      A, (P2_LASER)
.got:
    OR      A
    RET

; =============================================================================
; BULLET_SPLIT — the split laser. HL = a bullet that has just moved and
; isn't in a wall. A bullet with split state 1 (offset 6) splits at the first
; junction on its way: an opening sideways, read from NAVMAP (its direction
; bits are numbered like DIR_*, so a bit number is a direction).
;   one side open:   a split bullet goes that way, the bullet keeps going
;   both sides open: the bullet turns to one side, the split bullet the other
; It is checked once per tile, when the bullet's travel coordinate is in the
; first half of a tile; the turning bullet(s) snap to the tile there. A
; bullet fired off the tile grid across its path (e.g. sideways from a
; vertical corridor) never splits. State 2 (just fired) waits one tick, so a
; bullet fired at a junction doesn't split on the spot. If the player's split
; bullet is still flying, the bullet keeps looking for the next junction.
; Preserves HL.
; =============================================================================
BULLET_SPLIT:
    PUSH    HL : POP IX
    LD      A, (IX+6) : OR A : RET Z            ; doesn't split
    CP      2 : JR C, .armed
    DEC     (IX+6)                              ; just fired: arm for next tick
    RET
.armed:
    PUSH    HL
    LD      A, (IX+2) : CP DIR_UP : JR NC, .vertical
    ; Horizontal: Y must be on the grid, X in the first half of a tile
    LD      A, (IX+1) : AND 7 : JP NZ, .done
    LD      A, (IX+0) : AND 7 : CP 4 : JP NC, .done
    LD      A, (IX+0) : AND 0xF8 : LD D, A      ; D = snapped X
    LD      E, (IX+1)                           ; E = Y
    LD      C, (1 << DIR_UP) | (1 << DIR_DOWN)  ; sideways = up/down
    JR      .lookup
.vertical:
    LD      A, (IX+0) : AND 7 : JP NZ, .done
    LD      A, (IX+1) : AND 7 : CP 4 : JP NC, .done
    LD      D, (IX+0)                           ; D = X
    LD      A, (IX+1) : AND 0xF8 : LD E, A      ; E = snapped Y
    LD      C, (1 << DIR_RIGHT) | (1 << DIR_LEFT)
.lookup:
    ; HL = NAVMAP + (Y/8)*32 + X/8 = NAVMAP + Y*4 + X/8 (Y is a multiple of 8)
    LD      L, E : LD H, 0 : ADD HL, HL : ADD HL, HL
    LD      A, D : RRCA : RRCA : RRCA : AND 0x1F
    ADD     A, L : LD L, A                      ; no carry: L is a multiple of 32
    LD      A, H : ADD A, NAVMAP >> 8 : LD H, A ; (NAVMAP is 256-aligned)
    LD      A, (HL) : AND C : JR Z, .done       ; no opening sideways
    LD      C, A                                ; C = open sideways directions
    ; The player's split bullet must be free
    LD      HL, SPLIT_BULLETS
    LD      A, (IX+3) : OR A : JR Z, .slot
    LD      L, (SPLIT_BULLETS + BULLET_SIZE) & 0xFF
.slot:
    PUSH    HL : POP IY
    LD      A, (IY+4) : OR A : JR NZ, .done     ; still flying: next junction
    LD      (IX+6), 0                           ; splits only once
    ; B = the split bullet's direction, the lowest open bit
    LD      B, 0 : LD A, C
.bit:
    RRCA : JR C, .got_dir
    INC     B : JR .bit
.got_dir:
    ; Both sides open (two bits)? Then the bullet itself turns to the other one
    LD      A, C                                ; A = open bits
    LD      H, B : INC H : LD L, 1              ; L = 1 << B
.mask:
    DEC     H : JR Z, .masked
    SLA     L : JR .mask
.masked:
    XOR     L : JR Z, .spawn                    ; only one side: keep going
    ; A = the other side's bit → its direction into the bullet
    LD      H, 0
.bit2:
    RRCA : JR C, .turn
    INC     H : JR .bit2
.turn:
    LD      (IX+2), H
    LD      (IX+0), D : LD (IX+1), E            ; snap to the junction
.spawn:
    LD      (IY+0), D
    LD      (IY+1), E
    LD      (IY+2), B
    LD      A, (IX+3) : LD (IY+3), A            ; owner
    LD      (IY+4), 1                           ; active
    LD      (IY+6), 0                           ; doesn't split again
    LD      A, (IX+7) : LD (IY+7), A            ; same color
.done:
    POP     HL
    RET

; =============================================================================
; INIT_EXPLOSIONS — initialize explosions
; =============================================================================
INIT_EXPLOSIONS:
    LD      HL, EXPLOSIONS
    LD      B, EXPL_SIZE * 2
.clr:
    XOR     A : LD (HL), A : INC HL : DJNZ .clr
    RET

; =============================================================================
; START_EXPLOSION — start an explosion
; Input: B=X, C=Y
; =============================================================================
START_EXPLOSION:
    LD      HL, EXPLOSIONS + 2              ; slot 0 timer
    LD      A, (HL) : OR A : JR Z, .slot0
    LD      HL, EXPLOSIONS + EXPL_SIZE + 2  ; slot 1 timer
    LD      A, (HL) : OR A : RET NZ         ; both in use
    DEC     HL : DEC     HL                 ; slot 1 base (X)
    JR      .fill
.slot0:
    DEC     HL : DEC     HL                 ; slot 0 base (X)
.fill:
    LD      (HL), B                         ; X
    INC     HL
    LD      (HL), C                         ; Y
    INC     HL
    LD      A, EXPL_TIMER_MAX : LD (HL), A  ; Timer
    RET

; =============================================================================
; UPDATE_EXPLOSIONS — count down explosion timers
; =============================================================================
UPDATE_EXPLOSIONS:
    LD      HL, EXPLOSIONS + 2              ; slot 0 timer
    LD      A, (HL) : OR A : JR Z, .e1
    DEC     A : LD (HL), A
.e1:
    LD      HL, EXPLOSIONS + EXPL_SIZE + 2  ; slot 1 timer
    LD      A, (HL) : OR A : RET Z
    DEC     A : LD (HL), A
    RET

; =============================================================================
; DRAW_EXPLOSIONS — draw explosions (sprites SPR_EXPLOSIONS, +1)
; Timer 20-11 → Explosion 1 (bright), Timer 10-1 → Explosion 2 (fading)
; =============================================================================
DRAW_EXPLOSIONS:
    ; --- Explosion 0 → sprite SPR_EXPLOSIONS ---
    LD      HL, EXPLOSIONS
    LD      A, (HL) : LD B, A   ; B = X
    INC     HL
    LD      A, (HL) : LD C, A   ; C = Y
    INC     HL
    LD      A, (HL)             ; A = Timer
    OR      A : JR Z, .hide0
    LD      D, EXPL_PAT2 : LD E, EXPL_COLOR2
    CP      11 : JR C, .show0
    LD      D, EXPL_PAT1 : LD E, EXPL_COLOR1
.show0:
    LD      HL, VRAM_SPRITE_ATT + SPR_EXPLOSIONS*4 : CALL VDP_SETW
    LD      A, C : DEC A : OUT (VDP_DATA), A
    LD      A, B : OUT (VDP_DATA), A
    LD      A, D : OUT (VDP_DATA), A
    LD      A, E : OUT (VDP_DATA), A
    JR      .expl1
.hide0:
    LD      HL, VRAM_SPRITE_ATT + SPR_EXPLOSIONS*4 : CALL HIDE_SPRITE

    ; --- Explosion 1 → sprite SPR_EXPLOSIONS+1 ---
.expl1:
    LD      HL, EXPLOSIONS + EXPL_SIZE
    LD      A, (HL) : LD B, A
    INC     HL
    LD      A, (HL) : LD C, A
    INC     HL
    LD      A, (HL)
    OR      A : JR Z, .hide1
    LD      D, EXPL_PAT2 : LD E, EXPL_COLOR2
    CP      11 : JR C, .show1
    LD      D, EXPL_PAT1 : LD E, EXPL_COLOR1
.show1:
    LD      HL, VRAM_SPRITE_ATT + (SPR_EXPLOSIONS+1)*4 : CALL VDP_SETW
    LD      A, C : DEC A : OUT (VDP_DATA), A
    LD      A, B : OUT (VDP_DATA), A
    LD      A, D : OUT (VDP_DATA), A
    LD      A, E : OUT (VDP_DATA), A
    RET
.hide1:
    LD      HL, VRAM_SPRITE_ATT + (SPR_EXPLOSIONS+1)*4 : CALL HIDE_SPRITE
    RET
