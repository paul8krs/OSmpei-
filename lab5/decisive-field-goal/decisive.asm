bits 16
cpu 386
org 0x7c00

; Параметры экрана, ворот и удара.
%define CELL(x,y) (160*((y)+2)+2*((x)+19))
STATUS     equ 24*160+38         ; адрес строки подсказки
CLOCK      equ 0x046c           ; счётчик тактов BIOS
START_X    equ 27               ; столбец мяча на старте
START_Y    equ 20               ; строка мяча на старте
GOAL_TOP   equ 2                ; верхняя строка стоек
POST_LEFT  equ 10               ; столбец левой стойки
POST_RIGHT equ 18               ; столбец правой стойки
CROSSBAR   equ 7                ; строка перекладины
GOAL_MID   equ (POST_LEFT+POST_RIGHT)/2 ; столбец опоры ворот
%if CROSSBAR <= GOAL_TOP || POST_RIGHT <= POST_LEFT
    %error "Invalid goal geometry"
%endif
FRAMES     equ 32               ; последний кадр полёта
AIM_LAST   equ 8                ; крайний индекс луча
POWER_MAX  equ 5                ; число делений силы
POWER_TICK equ 6                ; тактов BIOS на одно деление силы
FIELD_TEXT equ 0x2f             ; белый на зелёном
GOAL_COLOR equ 0x2e             ; жёлтый на зелёном
EMPTY      equ FIELD_TEXT*256+' '
DIM_DOT    equ 0x272e           ; серая точка
LIT_DOT    equ 0x2e2a           ; жёлтая звёздочка
BALL       equ 0x266f           ; коричневый мяч
GOOD_BALL  equ 0x2a6f           ; зелёный мяч
MISS_BALL  equ 0x2c6f           ; красный мяч
KEY_ENTER  equ 0x1c             ; скан-код Enter
ESC        equ 0x01             ; скан-код Esc
RELEASE    equ 0x80             ; бит отпускания клавиши

; Загрузчик. Читает продолжение образа в память.
    jmp 0:boot
boot:
    cli
    xor ax, ax
    mov ss, ax
    mov sp, 0x7c00
    mov ds, ax
    mov es, ax
    cld
    sti
    mov bx, game
    mov ax, 0x0200+SECTORS       ; чтение секторов BIOS
    mov cx, 2                   ; цилиндр 0, сектор 2
    xor dh, dh                  ; головка 0, номер дисковода уже в DL
    int 0x13
    jnc game                    ; чтение без ошибки
    mov si, disk_error
.error:
    lodsb
    test al, al
    jz .stop
    mov ah, 0x0e
    xor bx, bx
    int 0x10
    jmp .error
.stop:
    hlt
    jmp .stop
disk_error db 'Disk read failed',0
times 510-($-$$) db 0
dw 0xaa55

; Настройка экрана и ввода.
game:
    mov ax, 3                   ; текстовый режим 80×25
    int 0x10
    mov ah, 1
    mov cx, 0x2000              ; скрыть курсор
    int 0x10
    mov ax, 0xb800
    mov es, ax
    in al, 0x21
    or al, 2                    ; клавиатуру читаем через порты
    out 0x21, al

menu:                           ; выбор интервала движения луча
    call draw_field
    mov si, menu_text
    call status
.choose:
    call next_tick
    sub al, 2                   ; скан-коды 02h, 03h, 04h дают индексы 0, 1, 2
    cmp al, 2
    ja .choose
    movzx bx, al
    mov al, [speeds+bx]
    mov [aim_speed], al         ; интервал выбранной сложности

attempt:                        ; прицеливание между крайними углами
    call draw_field
    mov si, aim_text
    call status
    mov byte [aim], 0           ; индекс направления
    mov byte [aim_delta], 1     ; шаг угла: +1 или −1
    mov byte [power], POWER_MAX ; число горящих точек
    call draw_ray
    mov al, [aim_speed]
    mov [delay], al             ; задержка текущего этапа
aim_loop:
    call wait_step
    cmp al, ESC
    je menu
    cmp al, KEY_ENTER
    je power_start
    call erase_ray
    mov al, [aim_delta]
    add [aim], al
    cmp byte [aim], 0
    je .turn
    cmp byte [aim], AIM_LAST
    jne .paint
.turn:
    neg byte [aim_delta]        ; развернуть луч
.paint:
    call draw_ray
    jmp aim_loop

power_start:                    ; шкала из 1–5 точек на фиксированном луче
    mov si, power_text
    call status
    mov byte [power], 1
    call draw_ray
    mov byte [delay], POWER_TICK
power_loop:
    call wait_step
    cmp al, ESC
    je menu
    cmp al, KEY_ENTER
    je flight_start
    inc byte [power]
    cmp byte [power], POWER_MAX
    jbe .paint
    mov byte [power], 1
.paint:
    call draw_ray
    jmp power_loop

flight_start:                   ; выбор таблиц и запуск полёта
    call erase_ray
    mov si, flight_text
    call status
    movzx bx, byte [aim]
    add bx, bx
    mov ax, [x_paths+bx]
    mov [x_path], ax             ; адрес таблицы X
    movzx bx, byte [power]
    dec bx                      ; сила 1–5, индекс строки Y 0–4
    add bx, bx
    mov ax, [y_paths+bx]
    mov [y_path], ax             ; адрес таблицы Y
    mov word [frame], 0          ; номер кадра
    mov di, CELL(START_X,START_Y)
    mov [ball_cell], di          ; адрес клетки мяча
flight_loop:
    call next_tick
    cmp al, ESC
    je menu
    mov di, [ball_cell]
    mov ax, [under_ball]         ; прежний символ и атрибут клетки
    mov [es:di], ax              ; восстановить прежнюю клетку
    inc word [frame]
    call flight_cell
    mov [ball_cell], di
    mov ax, [es:di]
    mov [under_ball], ax
    mov word [es:di], BALL
    cmp word [frame], FRAMES
    jb flight_loop

    ; Результат. Проверяет последнюю клетку относительно ворот.
    mov si, wide_text
    cmp byte [ball_x], POST_LEFT ; текущий столбец мяча
    jbe .miss
    cmp byte [ball_x], POST_RIGHT
    jae .miss
    mov si, low_text
    cmp byte [ball_y], CROSSBAR  ; текущая строка мяча
    jae .miss
    mov si, good_text
    mov ax, GOOD_BALL
    jmp result
.miss:
    mov ax, MISS_BALL
result:
    mov [es:di], ax
    call status
.wait:
    call next_tick
    cmp al, ESC
    je menu
    cmp al, KEY_ENTER
    je attempt
    jmp .wait

flight_cell:                    ; берёт X и Y кадра и вычисляет адрес VGA
    mov si, [frame]
    mov bx, [x_path]
    mov al, [bx+si]
    mov [ball_x], al
    mov bx, [y_path]
    mov al, [bx+si]
    mov [ball_y], al
    xor ah, ah
    imul di, ax, 160
    mov al, [ball_x]
    add ax, ax
    add di, ax
    add di, CELL(0,0)
    ret

wait_step:                      ; ждёт шаг таймера, Enter или Esc
    mov cl, [delay]
.wait:
    call next_tick
    cmp al, KEY_ENTER
    je .done
    cmp al, ESC
    je .done
    dec cl
    jnz .wait
.done:
    ret

next_tick:                      ; опрашивает клавиатуру на каждом такте BIOS
    mov ax, [CLOCK]
    cmp ax, [last_tick]          ; предыдущий такт
    jne .tick
    hlt
    jmp next_tick
.tick:
    mov [last_tick], ax
.read:
    in al, 0x64
    test al, 1
    jz .none
    mov ah, al
    in al, 0x60
    test ah, 0x20                ; данные второго устройства PS/2
    jnz .read
    cmp al, KEY_ENTER+RELEASE
    je .release
    test al, RELEASE
    jnz .read
    cmp al, KEY_ENTER
    jne .done
    cmp byte [enter_down], 0     ; признак удержания Enter
    jne .read
    mov byte [enter_down], 1
.done:
    ret
.release:
    mov byte [enter_down], 0
    jmp .read
.none:
    xor al, al
    ret

; Луч. Рисует или стирает пять точек по таблице.
draw_ray:
    mov dx, DIM_DOT
    mov cl, [power]
    jmp ray
erase_ray:
    mov dx, EMPTY
    xor cl, cl
ray:
    movzx bx, byte [aim]
    add bx, bx
    mov si, [rays+bx]
    mov bp, POWER_MAX
.paint:
    lodsw
    mov di, ax
    mov ax, dx
    cmp cl, 0
    je .put
    mov ax, LIT_DOT
    dec cl
.put:
    stosw
    dec bp
    jnz .paint
    ret

draw_field:                     ; заполняет экран и печатает разметку
    xor di, di
    mov ax, EMPTY
    mov cx, 80*25
    rep stosw
    mov si, title
    mov di, 38
    mov dl, FIELD_TEXT
    call print
    mov si, field_marks
    mov bp, CELL(0,10)
.row:
    mov di, bp
    call print
    add bp, 160
    cmp byte [si], 0
    jne .row
    call draw_goal
    mov di, CELL(START_X,START_Y)
    mov ax, [es:di]
    mov [under_ball], ax
    mov word [es:di], BALL
    ret

; Ворота. Рисует стойки, перекладину и опору.
draw_goal:
    mov di, CELL(POST_LEFT,GOAL_TOP)
    mov ax, GOAL_COLOR*256+'|'
    mov cx, CROSSBAR-GOAL_TOP
.posts:
    mov [es:di], ax
    mov [es:di+2*(POST_RIGHT-POST_LEFT)], ax
    add di, 160
    loop .posts
    mov word [es:CELL(GOAL_MID,CROSSBAR+1)], ax
    mov word [es:CELL(GOAL_MID,CROSSBAR+2)], ax
    mov ax, GOAL_COLOR*256+'+'
    stosw
    mov ax, GOAL_COLOR*256+'-'
    mov cx, POST_RIGHT-POST_LEFT-1
    rep stosw
    mov ax, GOAL_COLOR*256+'+'
    stosw
    ret

; Подсказка. Очищает нижнюю строку и печатает текст.
status:
    mov di, STATUS
    mov ax, EMPTY
    mov cx, 60
    rep stosw
    mov di, STATUS
    mov dl, FIELD_TEXT
print:
    lodsb
    test al, al
    jz .done
    mov ah, dl
    stosw
    jmp print
.done:
    ret

; Надписи экрана и значения по умолчанию.
title db '|_|  DECISIVE FIELD GOAL OS  |_|',0
menu_text db '1 EASY    2 NORMAL    3 HARD',0
aim_text db 'ENTER: lock aim   ESC: menu',0
power_text db 'ENTER: kick   ESC: menu',0
flight_text db 'KICK...',0
good_text db 'GOOD       ENTER: retry   ESC: menu',0
wide_text db 'WIDE/POST  ENTER: retry   ESC: menu',0
low_text db 'LOW/BAR    ENTER: retry   ESC: menu',0
speeds db 5,3,2                  ; такты BIOS на шаг для уровней 1–3
aim_speed db 3
aim db 0
aim_delta db 1
power db 1
delay db 0
enter_down db 0
last_tick dw 0
frame dw 0
x_path dw 0
y_path dw 0
ball_cell dw 0
under_ball dw 0
ball_x db 0
ball_y db 0

; Разметка. Символы поля со строки 10.
field_marks:
    db '    - - - - - - - - - - - - - -  \',0
    db '             E N D   Z O N E      \',0
    db '                                   \',0
    db '     -   -   -   -   -   -   -  10  \',0
    db '                                     \',0
    db '                                      \',0
    db '     -   -   -   -   -   -    -    20  \',0
    db '                                        \',0
    db '                                         \',0
    db '     -   -   -   -   -     -   -   -  30  \',0
    db '                                           \',0
    db 0

; Лучи. По пять адресов VGA от мяча к дальнему краю.
rays dw ray0,ray1,ray2,ray3,ray4,ray5,ray6,ray7,ray8
ray0 dw CELL(23,19),CELL(20,18),CELL(16,16),CELL(13,15),CELL(9,14)
ray1 dw CELL(24,19),CELL(21,18),CELL(18,16),CELL(15,15),CELL(12,14)
ray2 dw CELL(25,19),CELL(22,17),CELL(20,16),CELL(17,14),CELL(15,13)
ray3 dw CELL(25,18),CELL(23,17),CELL(22,15),CELL(20,14),CELL(18,12)
ray4 dw CELL(26,18),CELL(25,17),CELL(23,15),CELL(22,14),CELL(21,12)
ray5 dw CELL(26,18),CELL(26,17),CELL(25,15),CELL(25,14),CELL(24,12)
ray6 dw CELL(27,18),CELL(27,17),CELL(27,15),CELL(27,14),CELL(27,12)
ray7 dw CELL(28,19),CELL(28,17),CELL(29,16),CELL(29,14),CELL(30,13)
ray8 dw CELL(28,19),CELL(29,18),CELL(31,16),CELL(32,15),CELL(33,14)

; Траектории. Таблицы X по углу и Y по силе, кадры 0–32.
x_paths dw x0,x1,x2,x3,x4,x5,x6,x7,x8
x0 db 27,26,26,25,24,23,23,22,21,21,20,19,19,18,17,17,16,15,15,14,13,13,12,12,11,10,10,9,8,8,7,7,6
x1 db 27,26,26,25,24,24,23,23,22,21,21,20,19,19,18,18,17,16,16,15,15,14,14,13,12,12,11,11,10,10,9,9,8
x2 db 27,26,26,25,25,24,24,23,22,22,21,21,20,20,19,19,18,17,17,16,16,15,15,14,14,13,13,12,12,11,11,10,10
x3 db 27,26,26,25,25,24,24,23,23,22,22,21,21,20,20,19,19,19,18,18,17,17,16,16,15,15,15,14,14,13,13,12,12
x4 db 27,27,26,26,25,25,25,24,24,24,23,23,22,22,22,21,21,20,20,20,19,19,18,18,17,17,17,16,16,15,15,14,14
x5 db 27,27,27,26,26,26,26,25,25,25,25,24,24,24,23,23,23,22,22,22,21,21,21,20,20,19,19,18,18,17,17,16,16
x6 db 27,27,27,27,27,27,27,27,26,26,26,26,26,26,25,25,25,24,24,24,23,23,23,22,22,22,21,21,20,20,19,19,18
x7 db 27,27,27,27,28,28,28,28,28,28,28,28,27,27,27,27,27,27,26,26,26,25,25,25,24,24,23,23,22,22,21,21,20
x8 db 27,27,28,28,28,28,29,29,29,29,29,29,29,29,29,29,29,29,28,28,28,28,27,27,26,26,26,25,24,24,23,23,22
y_paths dw y0,y1,y2,y3,y4
y0 db 20,19,19,18,17,16,16,15,14,14,13,13,12,12,11,11,10,10,10,9,9,9,9,9,9,9,10,10,10,10,11,11,11
y1 db 20,19,18,17,16,15,15,14,13,13,12,12,11,11,10,10,9,9,9,8,8,8,8,8,8,8,8,8,8,8,9,9,9
y2 db 20,19,18,17,16,15,14,13,12,11,11,10,9,9,8,8,7,7,7,6,6,6,6,6,6,6,6,6,6,6,7,7,7
y3 db 20,19,18,17,16,15,14,13,12,11,10,9,8,8,7,7,6,6,5,5,4,4,4,4,4,4,5,5,5,5,6,6,6
y4 db 20,19,18,17,16,15,14,13,12,11,10,9,8,7,7,6,5,5,4,4,3,3,3,3,3,3,4,4,4,4,5,5,5

; Размер образа. Округляет длину до числа секторов.
end_game:
SECTORS equ (end_game-game+511)/512 ; число читаемых секторов
times 17-SECTORS db 0            ; проверка предела дорожки
times 1474560-($-$$) db 0
