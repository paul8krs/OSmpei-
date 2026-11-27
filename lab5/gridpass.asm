; GRID PASS OS - 16-bit BIOS game. Positions use the VGA row stride.
bits 16
cpu 386
org 0x7c00

PITCH       equ 80
WIDTH       equ 32
HEIGHT      equ 16
QB_ROW      equ (HEIGHT-1)*PITCH
BIOS_TICK   equ 0x46c
BIOS_DAY    equ 0x1800b0       ; BIOS tick count returns to zero at midnight
PULSE_TICKS equ 2              ; base interval in BIOS ticks
STEP_TICKS  equ 8              ; receiver and coverage interval
%define TRACK 24
%ifndef RUSH_STEP
    %define RUSH_STEP 10       ; first pursuit step, counting from 1
%endif
%if RUSH_STEP < 1 || RUSH_STEP > TRACK
    %error "RUSH_STEP must be within 1..TRACK"
%endif
; BP walks bits 4..15 in a 24-tick cycle. Pursuit aligns with its first step.
FIRST_PHASE   equ 1 << 4
PLAYER_PHASES equ 0x1110       ; every fourth pulse (8 ticks)
BALL_PHASES   equ 0x5550       ; every second pulse (4 ticks)
RUSH_PHASES   equ 0x2490 << ((RUSH_STEP * STEP_TICKS / PULSE_TICKS) % 3) ; 6 ticks
FREE        equ -1
RUSH        equ -2
READY       equ 0
LIVE        equ 1
FLIGHT      equ 2
CAUGHT      equ 3
INTERCEPTED equ 4
SACK        equ 5
INCOMPLETE  equ 6
MENU        equ 7
FRAME       equ 0xa000
%define AT(x,y) (FRAME+2*((y)*PITCH+(x)))
%define CELL(x,y) ((y)*PITCH+(x))

    jmp 0:boot
boot:
    cli
    xor ax, ax
    mov ss, ax
    mov sp, 0x7c00
    mov ds, ax
    mov es, ax
    sti
    cld
    mov bx, game
    mov ax, 0x0200+SECTORS
    mov cx, 2                  ; start at sector 2, boot drive in DL
    xor dh, dh
    int 0x13
    jnc game
    mov ax, 0x1301             ; BIOS writes the disk error as one string
    mov bx, 7
    mov cx, disk_error.len
    mov bp, disk_error
    xor dx, dx
    int 0x10
    cli
    hlt
disk_error db 'GRID PASS OS: disk read error'
    .len equ $-disk_error

; Static screen text fits in the boot sector; the gameplay code is on disk after it.
logo db 10,10,'GRID PASS OS',10,10,'+---+---+---+---+',10
     db '| G | P | O | S |  ^',10,'+---+---+---+---+  1',10,10
     db 'SELECT A ROUTE',10,'[1] SLANTS',10,'[2] VERTICALS',10,'[3] SWITCHBACKS',0
status dw ready,live,flight,caught,intercepted,sack,incomplete,logo
ready db 'READY - ENTER TO START',0
live db 'LIVE',0
flight db 'PASS IN FLIGHT',0
caught db 'CAUGHT',0
intercepted db 'INTERCEPTED',0
sack db 'SACK',0
incomplete db 'INCOMPLETE',0
hud db 'GRID PASS OS'
    times 21 db 10
    db '< > Move | ENTER Start/pass/retry | ESC Menu',10
    db 'Green BG: tight catch | Red BG: shared cell',0
times 510-($-$$) db 0
dw 0xaa55

game:
    mov ax, 3
    int 0x10
    mov ah, 1
    mov cx, 0x2000             ; hide cursor
    int 0x10
    in al, 0x21
    or al, 2                  ; poll PS/2 ourselves, leave the BIOS timer on
    out 0x21, al
play:
    call draw
.poll:
    call take_key
    test al, al
    jz .clock
    call action
    jmp play
.clock:
    mov al, [state]
    dec al
    cmp al, FLIGHT-LIVE
    ja .sleep
    mov eax, [BIOS_TICK]
    mov edx, eax
    sub eax, [clock_tick]
    jnc .elapsed
    add eax, BIOS_DAY
.elapsed:
    cmp eax, PULSE_TICKS
    jb .sleep
    mov [clock_tick], edx
    call step_simulation
    jmp play
.sleep:
    hlt
    jmp .poll

; Track key press and release to ignore auto-repeat.
take_key:
    in al, 0x64
    test al, 1
    jz .empty
    mov ah, al
    in al, 0x60
    test ah, 0x20
    jnz take_key
    btr ax, 7                  ; remove the break bit; CF tells make from break
    movzx bx, al
    setnc ah                   ; 1 for press, 0 for release
    cmp [held+bx], ah
    mov [held+bx], ah
    je take_key                ; unchanged, including keyboard auto-repeat
    test ah, ah
    jz take_key
    ret
.empty:
    xor al, al
    ret

random:                        ; full-period 16-bit LCG, upper bits first
    imul ax, [seed], 25173
    add ax, 13849
    mov [seed], ax
    xchg al, ah
    ret

action:
    mov ah, [state]
    cmp ah, MENU
    je .choose
    cmp al, 0x1c
    je .enter
    cmp al, 1
    je .escape
    cmp ah, LIVE
    jne .done
    sub al, 0x4b
    test al, 0xfd             ; accept only 0 (left) and 2 (right)
    jne .done
    dec al
    cbw
    add ax, [qb]
    cmp ax, QB_ROW+1
    jb .done
    cmp ax, QB_ROW+WIDTH-2
    ja .done
    mov [qb], ax
    jmp check_sack
.done:
    ret
.enter:
    cmp ah, FLIGHT
    ja new_play
    je .done
    inc byte [state]           ; READY -> LIVE or LIVE -> FLIGHT
    test ah, ah
    jz .start
    mov ax, [qb]
    mov [ball], ax
    ret
.start:
    mov eax, [BIOS_TICK]
    mov [clock_tick], eax
    mov bp, FIRST_PHASE
    ret
.escape:
    mov byte [state], MENU
    ret
.choose:
    sub al, 2                  ; scan codes for 1, 2, 3
    cmp al, 2
    ja .done
    movzx ax, al
    imul ax, 8+4*TRACK
    add ax, routes
    mov [route_base], ax
new_play:
    mov ax, [BIOS_TICK]
    xor [seed], ax
    mov byte [state], READY
    mov byte [age], 0
    mov si, spawn_slots
    mov di, defender
    mov cx, 4
.spawn:
    call random
    xchg ax, dx
    lodsw
    and dx, 7
    add ax, dx
    stosw
    loop .spawn
    mov si, [route_base]
    mov cl, 4
    rep movsw
    ; DI advances through the QB, then the ball, then the four marks.
    mov ax, QB_ROW+15
    stosw
    mov ax, FREE
    mov cl, 5
    rep stosw                 ; clear the ball position and all four marks
    ret

; Update due players first and check both cells of a moving ball.
step_simulation:
    shl bp, 1
    jnc .move
    mov bp, FIRST_PHASE
.move:
    call move_actors
    cmp byte [state], FLIGHT
    jne check_sack
    call test_ball
    cmp byte [state], FLIGHT
    jne .done
    test bp, BALL_PHASES
    jz .done
    sub word [ball], PITCH
    jns test_ball
    mov byte [state], INCOMPLETE
.done:
    ret

move_actors:
    test bp, PLAYER_PHASES
    jz move_defenders
    movzx si, byte [age]
    cmp si, TRACK
    jae move_defenders
    inc byte [age]
    mov bx, [route_base]
    add bx, 8
    xor di, di
.route:
    movsx ax, byte [bx+si]
    add [runner+di], ax
    add bx, TRACK
    add di, 2
    cmp di, 8
    jb .route
    cmp byte [age], RUSH_STEP  ; choose rushers before moving the defenders
    jne move_defenders
    mov cx, 2
.pick:
    call random
    and ax, 6
    mov bx, ax
    cmp word [mark+bx], RUSH
    je .pick
    mov word [mark+bx], RUSH
    loop .pick
move_defenders:
    xor bx, bx
.player:
    mov ax, [mark+bx]          ; AL: runner index*2, AH: signed offset
    cmp ax, RUSH
    je .rush
    test bp, PLAYER_PHASES
    jz .next
    cmp ax, FREE
    je .assign
    movzx si, al
    movsx ax, ah
    add ax, [runner+si]
    jmp .store
.assign:
    call try_mark
    jmp .next
.rush:
    test bp, RUSH_PHASES
    jz .next
    mov ax, [defender+bx]
    mov dx, PITCH
    cmp ax, QB_ROW
    jb .advance
    cmp [qb], ax
    je .next
    sbb dx, dx
    or dx, 1                  ; -1 if QB is to the left, +1 otherwise
.advance:
    add ax, dx
.store:
    mov [defender+bx], ax
.next:
    add bx, 2
    cmp bx, 8
    jb .player
    ret

try_mark:
    xor si, si
.candidate:
    mov ax, [defender+bx]
    sub ax, [runner+si]
    mov di, cross
    call scan_four
    jne .next
    shl ax, 8                  ; pack the signed offset and runner index
    or ax, si
    mov cx, 2                 ; count the remaining places for this runner
    mov di, 6
.used:
    cmp [mark+di], ax
    je .next
    cmp [mark+di], al
    jne .advance
    dec cx
    jz .next
.advance:
    sub di, 2
    jns .used
    mov [mark+bx], ax
    ret
.next:
    add si, 2
    cmp si, 8
    jb .candidate
    ret

; Both the QB and ball check for a defender in their exact cell.
check_sack:
    mov ax, [qb]
    mov dl, SACK
defender_collision:
    mov di, defender
    call scan_four
    jne .done
    mov [state], dl
.done:
    ret

scan_four:
    mov cx, 4
    repne scasw
    ret

narrow:                        ; SI = runner index*2; ZF if marked above
    push ax
    mov ax, si
    mov ah, -PITCH
    mov di, mark
    call scan_four
    pop ax
    ret

test_ball:
    mov ax, [ball]
    mov dl, INTERCEPTED
    call defender_collision
    je .done                   ; exact defender cell takes priority
    xor si, si
.try:
    mov dx, [runner+si]
    sub dx, ax
    jz .caught
    inc dx
    cmp dx, 2
    ja .next
    call narrow
    jne .caught
.next:
    add si, 2
    cmp si, 8
    jb .try
.done:
    ret
.caught:
    mov byte [state], CAUGHT
    ret

draw:
    mov di, FRAME
    mov ax, 0x0720
    mov cx, PITCH*25
    rep stosw
    movzx bx, byte [state]
    shl bx, 1
    mov si, [status+bx]
    mov di, AT(24,3)
    call text
    cmp byte [state], MENU
    je present
    mov si, hud
    mov di, AT(24,1)
    call text
    mov di, AT(24,5)
    mov ax, 0x0720             ; space on a black background
    mov dx, 0x1020             ; space on a blue background
    mov si, HEIGHT-1
.row:
    mov cx, WIDTH
.tile:
    stosw
    xchg ax, dx
    loop .tile
    add di, (PITCH-WIDTH)*2
    xchg ax, dx               ; start the next row with the other color
    dec si
    jnz .row
    mov ax, 0x3020
    mov cx, WIDTH
    rep stosw
    xor bx, bx
.actor:
    mov ax, [defender+bx]      ; defenders, runners, QB, ball are contiguous
    test ax, ax
    js present
    mov dx, [style+bx]
    lea si, [bx-8]             ; unsigned range selects only receiver slots
    cmp si, 8
    jae .cell
    call narrow
    jne .cell
    mov dh, 0x2b              ; green background: tight catch
.cell:
    mov di, ax
    shl di, 1
    add di, AT(24,5)
    cmp byte [di], ' '
    je .paint
    and dh, 0x0f
    or dh, 0x40               ; any shared cell overrides the green background
.paint:
    mov [di], dx
    add bx, 2
    cmp bx, 20
    jb .actor
present:
    push word 0xb800
    pop es
    mov si, FRAME
    xor di, di
    mov cx, PITCH*25
    rep movsw
    push ds
    pop es
    ret
; NUL ends a string, LF starts a new line at its original column.
text:
    mov bx, di
    mov ah, 0x0f
.char:
    lodsb
    test al, al
    jz .done
    cmp al, 10
    jne .print
    add bx, PITCH*2
    mov di, bx
    jmp .char
.print:
    stosw
    jmp .char
.done:
    ret

; VGA word styles, in defender / runner / QB / ball order.
style dw 0x0c30, 0x0c30, 0x0c30, 0x0c30, 0x0b31, 0x0b31, 0x0b31, 0x0b31, 0x0f31, 0x0e31
cross dw -PITCH,PITCH,-1,1

seed dw 1
route_base dw 0
clock_tick dd 0
held times 128 db 0
; Keep these fields contiguous for new_play and draw.
state db MENU
age db 0
defender times 4 dw 0
runner times 4 dw 0
qb dw 0
ball dw -1
mark times 4 dw FREE

; Each defender starts at its anchor plus 0..7 columns.
; Far left/right, then near left/right. Keep all slots off the runner starts.
spawn_slots dw CELL(3,4), CELL(19,5), CELL(5,8), CELL(21,9)

; Four starting cells, then four padded lists of signed steps per scheme.
N equ -PITCH
S equ PITCH
E equ 1
W equ -1
%macro path 1+
%%start: db %1
    times TRACK-($-%%start) db 0
%endmacro
routes:
    dw CELL(5,13),CELL(12,12),CELL(19,12),CELL(26,13)
    path N,N,N, E,E,E,E,E,E,E, N,N,N,N,N,N,N, E,E,E,E,E
    path N,N,N,N, W,W,W,W,W, N,N,N,N,N,N, E,E,E,E,E
    path N,N,N,N,N, E,E,E,E,E,E,E, N,N,N,N, W,W,W
    path N,N, W,W,W,W,W, N,N,N,N,N,N,N, E,E,E,E,E,E
    dw CELL(7,13),CELL(13,11),CELL(19,11),CELL(25,13)
    path N,N,N,N,N,N,N,N,N,N,N, E,E,E,E,E, S,S,S,S
    path N,N,N,N,N,N, W,W,W, N,N,N,N, E,E,E,E,E,E
    path N,N,N,N,N,N,N,N,N, E,E,E,E,E, S,S,S,S
    path N,N,N,N,N,N,N, E,E,E, N,N,N,N,N, W,W,W,W,W
    dw CELL(4,12),CELL(12,13),CELL(20,13),CELL(28,12)
    path E,E,E,E,E, N,N,N,N, W,W,W,W,W, N,N,N,N,N, E,E,E
    path N,N,N,N,N, E,E,E,E, N,N,N,N, W,W,W,W, N,N
    path N,N,N,N, W,W,W, N,N,N,N, E,E,E,E,E, N,N,N
    path W,W,W,W, N,N,N,N,N, E,E,E,E,E, N,N,N,N,N, W,W,W,W

stage_end:
SECTORS equ (stage_end-game+511)/512
times 17-SECTORS db 0          ; sector 2 through the end of this floppy track
times 1474560-($-$$) db 0
