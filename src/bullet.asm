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
;   offset 5: fire cooldown (logic ticks left until the player may fire again)
;
; One bullet per player

BULLET_SIZE     EQU 8
BULLET_SPEED    EQU 4
BULLET_COLOR    EQU 15          ; white
FIRE_COOLDOWN   EQU 25          ; logic ticks (60/s on PAL and NTSC) from one
                                ; shot to the next, so holding fire doesn't
                                ; give a constant stream of bullets

BULLETS         EQU 0xC050      ; 2*8=16 bytes in RAM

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

    ; Clear both bullets
    LD      HL, BULLETS
    LD      B, BULLET_SIZE * 2
.clr:XOR    A : LD (HL), A : INC HL : DJNZ .clr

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
    ; Score based on owner
    LD      A, B : OR A
    JR      NZ, .sc_p2
    CALL    ADD_SCORE_P1
    RET
.sc_p2:
    CALL    ADD_SCORE_P2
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

    ; Move the bullets
    LD      HL, BULLETS : CALL UPDATE_BULLET
    LD      HL, BULLETS + BULLET_SIZE : CALL UPDATE_BULLET
    RET

.cool_down:
    LD      A, (HL) : OR A : RET Z
    DEC     (HL)
    RET

; =============================================================================
; DRAW_BULLETS — draw the bullets (sprites SPR_PBULLETS, +1)
; =============================================================================
DRAW_BULLETS:
    ; P1 bullet = sprite SPR_PBULLETS
    LD      A, (0xC054) : OR A : JR Z, .hide_p1
    LD      HL, VRAM_SPRITE_ATT + SPR_PBULLETS*4 : CALL VDP_SETW
    LD      A, (0xC051) : DEC A : OUT (VDP_DATA), A  ; Y, TMS9918A: Y-1
    LD      A, (0xC050) : OUT (VDP_DATA), A           ; X
    LD      HL, BULLET_DIR_PAT : LD A, (0xC052) : ADD A, L : LD L, A : LD A, (HL)
    OUT     (VDP_DATA), A                             ; pattern based on direction
    LD      A, BULLET_COLOR : OUT (VDP_DATA), A
    JR      .p2_bullet
.hide_p1:
    LD      HL, VRAM_SPRITE_ATT + SPR_PBULLETS*4 : CALL HIDE_SPRITE

    ; P2 bullet = sprite SPR_PBULLETS+1
.p2_bullet:
    LD      A, (0xC05C) : OR A : JR Z, .hide_p2
    LD      HL, VRAM_SPRITE_ATT + (SPR_PBULLETS+1)*4 : CALL VDP_SETW
    LD      A, (0xC059) : DEC A : OUT (VDP_DATA), A  ; Y, TMS9918A: Y-1
    LD      A, (0xC058) : OUT (VDP_DATA), A           ; X
    LD      HL, BULLET_DIR_PAT : LD A, (0xC05A) : ADD A, L : LD L, A : LD A, (HL)
    OUT     (VDP_DATA), A
    LD      A, BULLET_COLOR : OUT (VDP_DATA), A
    RET
.hide_p2:
    LD      HL, VRAM_SPRITE_ATT + (SPR_PBULLETS+1)*4 : CALL HIDE_SPRITE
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
