bits 64
default rel
%include "layout.inc"

global start
global resetGame, advanceGravity, handleKey, handleKeyRepeat, clearKeys, togglePause
global composeDisplayBoard, copyBytes, displayBoard, shapeTable
global score, charges, nextShape, paused, gameOver, dirty, quitRequested
global clearedRows, rowClearEvent
extern GetStdHandle, GetConsoleMode, SetConsoleMode
extern ReadConsoleInputW, WriteConsoleW, WriteFile, WaitForSingleObject
extern GetTickCount64, QueryPerformanceCounter, ExitProcess

; Настройки игры
FALL_MS             equ 650
POINTS_PER_ROW      equ 100
ROWS_PER_CHARGE     equ 3
BOARD_SIZE          equ BOARD_WIDTH * BOARD_HEIGHT
SPAWN_X             equ (BOARD_WIDTH - 2) / 2

STD_INPUT_HANDLE         equ -10
STD_OUTPUT_HANDLE        equ -11
STD_ERROR_HANDLE         equ -12
ENABLE_PROCESSED_INPUT   equ 0x0001
ENABLE_LINE_INPUT        equ 0x0002
ENABLE_ECHO_INPUT        equ 0x0004
ENABLE_WINDOW_INPUT      equ 0x0008
ENABLE_QUICK_EDIT_MODE   equ 0x0040
ENABLE_EXTENDED_FLAGS    equ 0x0080
ENABLE_VT_INPUT          equ 0x0200
ENABLE_PROCESSED_OUTPUT  equ 0x0001
ENABLE_VT_OUTPUT         equ 0x0004
DISABLE_NEWLINE_AUTO_RETURN equ 0x0008
KEY_EVENT                equ 1
WINDOW_BUFFER_SIZE_EVENT equ 4
INPUT_RECORD_SIZE        equ 20
KEY_DOWN_OFFSET          equ 4
REPEAT_COUNT_OFFSET      equ 8
VIRTUAL_KEY_OFFSET       equ 10
INPUT_BATCH              equ 32
WAIT_OBJECT_0            equ 0
WAIT_TIMEOUT             equ 258
INFINITE                 equ -1
VK_ESCAPE                equ 0x1B
VK_SPACE                 equ 0x20
VK_LEFT                  equ 0x25
VK_UP                    equ 0x26
VK_RIGHT                 equ 0x27
VK_DOWN                  equ 0x28

; Win64 ABI: 32 байта shadow space, место для пятого аргумента и локальных
; переменных. Перед каждым call RSP выровнен на 16 байт. Листовые процедуры
; не меняют RSP и используют только volatile-регистры.
STACK_FRAME equ 56
%macro PROC 1
%1:
    sub rsp, STACK_FRAME
.prologEnd:
    [section .pdata rdata align=4]
    dd %1 wrt ..imagebase, %1.end wrt ..imagebase, stackUnwind wrt ..imagebase
    [section .text]
%endmacro

%macro RETURN 0
    add rsp, STACK_FRAME
    ret
.end:
%endmacro

; Четыре ориентации на фигуру, по 16 байт каждая. Координаты отсчитываются
; от верхнего левого угла фигуры. Пара (-1, 0) завершает список клеток.
%macro CELLS 2-10
%%start:
    %rep %0
        db %1
        %rotate 1
    %endrep
    db -1, 0
    times ORIENTATION_SIZE - ($ - %%start) db 0
%endmacro

; Шаблон кадра в UTF-16. Рамка, подписи и пробелы остаются на месте.
%define U(x) __?utf16?__(x)
FIELD_COLUMNS   equ BOARD_WIDTH * 2 + 2
PANEL_X         equ FIELD_COLUMNS + 4
FRAME_COLUMNS   equ PANEL_X + 22
FRAME_ROW_BYTES equ (FRAME_COLUMNS + 2) * 2  ; включая CR и LF
%assign PANEL_ROWS 11
%assign BODY_ROWS BOARD_HEIGHT + 1
%if BODY_ROWS < PANEL_ROWS
    %assign BODY_ROWS PANEL_ROWS
%endif

%macro END_ROW 1
    times FRAME_COLUMNS - ($ - %1) / 2 dw ' '
    dw 13, 10
%endmacro

%macro BODY_ROW 1
%%rowStart:
    %if %1 < BOARD_HEIGHT
        dw '|'
        times BOARD_WIDTH * 2 dw ' '
        dw '|'
    %elif %1 = BOARD_HEIGHT
        dw '+'
        times BOARD_WIDTH * 2 dw '-'
        dw '+'
    %else
        times FIELD_COLUMNS dw ' '
    %endif
    times PANEL_X - FIELD_COLUMNS dw ' '
    %if %1 = 0
        dw U("Score: ")
    %elif %1 = 2
        dw U("Next: ")
    %elif %1 = 8
        dw U("Charges: ")
    %endif
    END_ROW %%rowStart
%endmacro

section .rdata
shapeTable:
    ; Домино
    CELLS 0,0, 1,0
    CELLS 0,0, 0,1
    CELLS 0,0, 1,0
    CELLS 0,0, 0,1
    ; Уголок
    CELLS 0,0, 0,1, 1,1
    CELLS 0,0, 1,0, 0,1
    CELLS 0,0, 1,0, 1,1
    CELLS 1,0, 0,1, 1,1
    ; Полоска
    CELLS 0,0, 1,0, 2,0
    CELLS 0,0, 0,1, 0,2
    CELLS 0,0, 1,0, 2,0
    CELLS 0,0, 0,1, 0,2
    ; П-образная
    CELLS 0,0, 1,0, 2,0, 0,1, 2,1
    CELLS 0,0, 1,0, 1,1, 0,2, 1,2
    CELLS 0,0, 2,0, 0,1, 1,1, 2,1
    CELLS 0,0, 1,0, 0,1, 0,2, 1,2
    ; Крест
    %rep 4
        CELLS 1,0, 0,1, 1,1, 2,1, 1,2
    %endrep
SHAPE_COUNT equ ($ - shapeTable) / (4 * ORIENTATION_SIZE)
DOMINO      equ 0

enterScreen dw 27, U("[?1049h"), 27, U("[?25l")
enterLength equ ($ - enterScreen) / 2
leaveScreen dw 27, U("[?25h"), 27, U("[?1049l")
leaveLength equ ($ - leaveScreen) / 2
consoleError db 'Console I/O failed. Start game.exe in an interactive Windows console.', 13, 10
consoleErrorLength equ $ - consoleError

frameTemplate:
    dw 27, U("[H")
frameHomeBytes equ $ - frameTemplate
.title:
    dw U("Переплавка")
    END_ROW .title
.top:
    dw '+'
    times BOARD_WIDTH * 2 dw '-'
    dw '+'
    END_ROW .top
%assign row 0
%rep BODY_ROWS
    BODY_ROW row
    %assign row row + 1
%endrep
    dw U("Arrows move/turn  Space drop  C remelt"), 13, 10
    dw U("P pause  R restart  Esc quit")
FRAME_BYTES equ $ - frameTemplate
BOARD_OFFSET equ frameHomeBytes + 2 * FRAME_ROW_BYTES
SCORE_OFFSET equ BOARD_OFFSET + (PANEL_X + 7) * 2
NEXT_OFFSET equ BOARD_OFFSET + 2 * FRAME_ROW_BYTES + (PANEL_X + 6) * 2
PREVIEW_OFFSET equ BOARD_OFFSET + 4 * FRAME_ROW_BYTES + PANEL_X * 2
CHARGES_OFFSET equ BOARD_OFFSET + 8 * FRAME_ROW_BYTES + (PANEL_X + 9) * 2
STATUS_OFFSET equ BOARD_OFFSET + 10 * FRAME_ROW_BYTES + PANEL_X * 2

; Имена длиной 6 символов идут в том же порядке, что и в shapeTable.
shapeNames dw U("Domino"), U("Corner"), U("Bar   "), U("U     "), U("Cross ")
playingText dw U("Playing  ")
pausedText  dw U("Paused   ")
overText    dw U("Game over")
cellGlyphs  dw ' ', ' ', '#', '#', '[', ']'

section .bss
inputHandle     resq 1
outputHandle    resq 1
nextFall        resq 1
inputMode       resd 1
outputMode      resd 1
eventsRead      resd 1
charsWritten    resd 1
activeX         resd 1
activeY         resd 1
activeShape     resd 1      ; номер фигуры * 4 + ориентация
nextShape       resd 1      ; номер фигуры
randomState     resd 1      ; состояние генератора, ноль до первого запуска
bagIndex        resd 1      ; индекс следующей фигуры в shapeBag
score           resd 1
charges         resd 1
rowsTowardCharge resd 1
inputConfigured resb 1
outputConfigured resb 1
quitRequested   resb 1
paused          resb 1
gameOver        resb 1
dirty           resb 1
keysHeld        resb 256    ; для действий, выполняемых один раз за нажатие
shapeBag        resb SHAPE_COUNT  ; одна запись каждого типа
board           resb BOARD_SIZE  ; 0 — пусто, 1 — закреплённая клетка
displayBoard    resb BOARD_SIZE  ; копия для отрисовки, 2 — активная клетка
clearedRows     resb BOARD_HEIGHT  ; 1 — исходный ряд с координатой y был полным
rowClearEvent   resb 1             ; метки действительны при ROW_EVENT_CLEARED
alignb 4
inputRecords    resb INPUT_BATCH * INPUT_RECORD_SIZE
frame           resb FRAME_BYTES

section .text
PROC start
    call setupConsole
    test eax, eax
    jz .error
    call resetGame

.loop:
    cmp byte [dirty], 0
    je .wait
    call drawFrame
    test eax, eax
    jz .error
    mov byte [dirty], 0
.wait:
    call waitForInput
    cmp eax, WAIT_TIMEOUT
    je .gravity
    cmp eax, WAIT_OBJECT_0
    jne .error
    call readInputBatch
    test eax, eax
    jz .error
    cmp byte [quitRequested], 0
    jne .finish
.gravity:
    call advanceGravity
    jmp .loop

.finish:
    call restoreConsole
    xor ecx, ecx
    call ExitProcess
    int3
.error:
    call restoreConsole
    mov ecx, STD_ERROR_HANDLE
    call GetStdHandle
    mov rcx, rax
    lea rdx, [consoleError]
    mov r8d, consoleErrorLength
    lea r9, [charsWritten]
    mov qword [rsp + 32], 0
    call WriteFile
    mov ecx, 1
    call ExitProcess
    int3
.end:

; Без аргументов. EAX = успех (ненулевое значение).
PROC setupConsole
    mov ecx, STD_INPUT_HANDLE
    call GetStdHandle
    mov [inputHandle], rax
    mov rcx, rax
    lea rdx, [inputMode]
    call GetConsoleMode
    test eax, eax
    jz .done
    mov rcx, [inputHandle]
    mov edx, [inputMode]
    and edx, ~(ENABLE_PROCESSED_INPUT | ENABLE_LINE_INPUT | ENABLE_ECHO_INPUT | ENABLE_QUICK_EDIT_MODE | ENABLE_VT_INPUT)
    or edx, ENABLE_EXTENDED_FLAGS | ENABLE_WINDOW_INPUT
    call SetConsoleMode
    test eax, eax
    jz .done
    mov byte [inputConfigured], 1

    mov ecx, STD_OUTPUT_HANDLE
    call GetStdHandle
    mov [outputHandle], rax
    mov rcx, rax
    lea rdx, [outputMode]
    call GetConsoleMode
    test eax, eax
    jz .done
    mov rcx, [outputHandle]
    mov edx, [outputMode]
    or edx, ENABLE_PROCESSED_OUTPUT | ENABLE_VT_OUTPUT | DISABLE_NEWLINE_AUTO_RETURN
    call SetConsoleMode
    test eax, eax
    jz .done
    mov byte [outputConfigured], 1
    lea rdx, [enterScreen]
    mov r8d, enterLength
    call writeConsoleText
.done:
    RETURN

; Без аргументов и результата. Возвращает исходный экран и режимы консоли.
PROC restoreConsole
    cmp byte [outputConfigured], 0
    je .input
    lea rdx, [leaveScreen]
    mov r8d, leaveLength
    call writeConsoleText
    mov rcx, [outputHandle]
    mov edx, [outputMode]
    call SetConsoleMode
.input:
    cmp byte [inputConfigured], 0
    je .done
    mov rcx, [inputHandle]
    mov edx, [inputMode]
    call SetConsoleMode
.done:
    RETURN

; Без аргументов. EAX = результат WaitForSingleObject.
; Консоль будит цикл при вводе, тайм-аут будит его для падения.
PROC waitForInput
    mov edx, INFINITE
    cmp byte [paused], 0
    jne .wait
    cmp byte [gameOver], 0
    jne .wait
    call GetTickCount64
    mov rdx, [nextFall]
    sub rdx, rax
    jg .wait
    xor edx, edx
.wait:
    mov rcx, [inputHandle]
    call WaitForSingleObject
    RETURN

; Без аргументов. EAX = 1 при успехе, 0 при ошибке.
; За проход берём ограниченную порцию событий, затем проверяем таймер.
PROC readInputBatch
    mov rcx, [inputHandle]
    lea rdx, [inputRecords]
    mov r8d, INPUT_BATCH
    lea r9, [eventsRead]
    call ReadConsoleInputW
    test eax, eax
    jz .done
    mov dword [rsp + 40], 0    ; индекс текущего INPUT_RECORD
.event:
    mov eax, [rsp + 40]
    cmp eax, [eventsRead]
    jae .success
    imul eax, INPUT_RECORD_SIZE
    lea rcx, [inputRecords]
    add rcx, rax
    call handleEvent
    cmp byte [quitRequested], 0
    jne .success
    inc dword [rsp + 40]
    jmp .event
.success:
    mov eax, 1
.done:
    RETURN

; RCX = INPUT_RECORD. Результата нет. Переходы jmp передают управление
; обработчикам с тем же адресом возврата.
handleEvent:
    cmp word [rcx], KEY_EVENT
    je .key
    cmp word [rcx], WINDOW_BUFFER_SIZE_EVENT
    jne .done
    mov byte [dirty], 1
.done:
    ret
.key:
    mov edx, [rcx + KEY_DOWN_OFFSET]
    movzx r8d, word [rcx + REPEAT_COUNT_OFFSET]
    movzx ecx, word [rcx + VIRTUAL_KEY_OFFSET]
    jmp handleKeyRepeat

; ECX = виртуальный код, EDX = 1 при нажатии и 0 при отпускании.
; R8D = число повторов (ноль считаем одним). Результата нет.
PROC handleKeyRepeat
    test edx, edx
    jz .single
    cmp ecx, VK_LEFT
    je .prepare
    cmp ecx, VK_RIGHT
    je .prepare
    cmp ecx, VK_DOWN
    jne .single
.prepare:
    test r8d, r8d
    jnz .save
    inc r8d
.save:
    mov [rsp + 40], ecx
    mov [rsp + 44], r8d
.repeat:
    cmp byte [paused], 0
    jne .done
    cmp byte [gameOver], 0
    jne .done
    mov ecx, [rsp + 40]
    mov edx, 1
    call handleKey
    cmp dword [rsp + 40], VK_DOWN
    je .next
    test eax, eax              ; дальнейшие сдвиги упрутся в ту же клетку
    jz .done
.next:
    dec dword [rsp + 44]
    jnz .repeat
    jmp .done
.single:
    call handleKey
.done:
    RETURN

; ECX = виртуальный код, EDX = 1 при нажатии и 0 при отпускании.
; При попытке горизонтального сдвига EAX = 1 при успехе, иначе 0.
handleKey:
    mov eax, ecx
    cmp eax, 255
    ja .done
    test edx, edx
    lea rdx, [keysHeld]
    jne .pressed
    mov byte [rdx + rax], 0
    ret
.pressed:
    cmp eax, VK_ESCAPE
    je .quit
    cmp eax, VK_LEFT
    je .activeOnly
    cmp eax, VK_RIGHT
    je .activeOnly
    cmp eax, VK_DOWN
    je .activeOnly
    cmp byte [rdx + rax], 0
    jne .done
    mov byte [rdx + rax], 1
    cmp eax, 'R'
    je resetGame
    cmp eax, 'P'
    je togglePause

.activeOnly:
    cmp byte [paused], 0
    jne .done
    cmp byte [gameOver], 0
    jne .done
    cmp eax, VK_LEFT
    je .left
    cmp eax, VK_RIGHT
    je .right
    cmp eax, VK_UP
    je rotatePiece
    cmp eax, VK_DOWN
    je stepDown
    cmp eax, VK_SPACE
    je dropPiece
    cmp eax, 'C'
    je remeltPiece
.done:
    ret
.left:
    mov ecx, [activeX]
    dec ecx
    jmp .move
.right:
    mov ecx, [activeX]
    inc ecx
.move:
    mov edx, [activeY]
    mov r8d, [activeShape]
    jmp tryPlace
.quit:
    mov byte [quitRequested], 1
    ret

; Без аргументов и результата. Используется клавишей P и кнопкой окна.
togglePause:
    cmp byte [gameOver], 0
    jne .done
    xor byte [paused], 1
    mov byte [dirty], 1
    jmp resetFallTimer
.done:
    ret

; Без аргументов и результата. При потере фокуса окно может не получить
; отпускание клавиши, поэтому снимаем все отметки о нажатиях.
clearKeys:
    lea rax, [keysHeld]
    xor ecx, ecx
.clear:
    mov qword [rax + rcx], 0
    add ecx, 8
    cmp ecx, 256
    jb .clear
    ret

; Без аргументов и результата. Очищает поле, счёт и состояние партии.
PROC resetGame
    lea rcx, [board]
    mov edx, BOARD_SIZE
.clear:
    mov byte [rcx], 0
    inc rcx
    dec edx
    jnz .clear
    xor eax, eax
    mov [score], eax
    mov [charges], eax
    mov [rowsTowardCharge], eax
    mov [paused], al
    mov [gameOver], al
    mov byte [rowClearEvent], ROW_EVENT_RESET
    mov dword [bagIndex], SHAPE_COUNT   ; новая партия начинает с новой пятёрки
    call drawNextShape
    mov [nextShape], eax
    call spawnPiece
    RETURN

; Без аргументов и результата. Ставит фигуру из предпросмотра на поле.
PROC spawnPiece
    mov r8d, [nextShape]
    shl r8d, 2
    mov ecx, SPAWN_X
    xor edx, edx
    call tryPlace
    test eax, eax
    setz byte [gameOver]
    call drawNextShape
    mov [nextShape], eax
    mov byte [dirty], 1
    call resetFallTimer
    RETURN

; Без аргументов. EAX = номер очередной фигуры.
PROC drawNextShape
    cmp dword [bagIndex], SHAPE_COUNT
    jb .take
    call refillBag
.take:
    mov ecx, [bagIndex]
    lea rdx, [shapeBag]
    movzx eax, byte [rdx + rcx]
    inc dword [bagIndex]
    RETURN

; Без аргументов и результата. Заполняет набор номерами типов и
; перемешивает по Фишеру — Йетсу, от последней позиции к первой.
PROC refillBag
    cmp dword [randomState], 0
    jne .fill
    lea rcx, [rsp + 40]         ; 64-битное значение счётчика Windows
    call QueryPerformanceCounter
    mov eax, [rsp + 40]
    xor eax, [rsp + 44]         ; объединяем две половины в 32 бита
    jnz .seeded
    mov eax, 1                 ; xorshift требует ненулевого состояния
.seeded:
    mov [randomState], eax
.fill:
    lea r10, [shapeBag]
    xor ecx, ecx
.type:
    mov [r10 + rcx], cl
    inc ecx
    cmp ecx, SHAPE_COUNT
    jb .type
    dec ecx                    ; ECX = текущий индекс i
    jz .done
.shuffle:
    call nextRandom
    xor edx, edx
    lea r8d, [rcx + 1]
    div r8d                    ; EDX = остаток от деления, индекс j от 0 до i
    mov al, [r10 + rcx]
    mov r8b, [r10 + rdx]
    mov [r10 + rcx], r8b
    mov [r10 + rdx], al
    dec ecx
    jnz .shuffle
.done:
    mov dword [bagIndex], 0
    RETURN

; Без аргументов. EAX = следующее число xorshift32. Меняет только EAX и EDX.
nextRandom:
    mov eax, [randomState]
    mov edx, eax
    shl edx, 13
    xor eax, edx
    mov edx, eax
    shr edx, 17
    xor eax, edx
    mov edx, eax
    shl edx, 5
    xor eax, edx
    mov [randomState], eax
    ret

; Без аргументов и результата. Назначает новый срок падения.
PROC resetFallTimer
    call GetTickCount64
    add rax, FALL_MS
    mov [nextFall], rax
    RETURN

; Без аргументов и результата. Один шаг, если наступил срок падения.
PROC advanceGravity
    cmp byte [paused], 0
    jne .done
    cmp byte [gameOver], 0
    jne .done
    call GetTickCount64
    cmp rax, [nextFall]
    jb .done
    add rax, FALL_MS
    mov [nextFall], rax
    call stepDown
.done:
    RETURN

; ECX = x, EDX = y, R8D = индекс ориентации. EAX = 1, если все клетки
; помещаются. Сохраняет три входных регистра. Без изменений состояния.
canPlace:
    mov eax, r8d
    shl eax, ORIENTATION_SHIFT
    lea r11, [shapeTable]
    add r11, rax
.cell:
    movsx r9d, byte [r11]
    test r9d, r9d
    js .fits
    add r9d, ecx
    cmp r9d, BOARD_WIDTH
    jae .blocked           ; unsigned: отрицательные координаты тоже вне поля
    movzx r10d, byte [r11 + 1]
    add r10d, edx
    cmp r10d, BOARD_HEIGHT
    jae .blocked
    imul r10d, BOARD_WIDTH
    add r10d, r9d
    lea rax, [board]
    cmp byte [rax + r10], 0
    jne .blocked
    add r11, 2
    jmp .cell
.fits:
    mov eax, 1
    ret
.blocked:
    xor eax, eax
    ret

; ECX = x, EDX = y, R8D = индекс ориентации. EAX = 1 при переносе.
PROC tryPlace
    call canPlace
    test eax, eax
    jz .done
    mov [activeX], ecx
    mov [activeY], edx
    mov [activeShape], r8d
    mov byte [dirty], 1
.done:
    RETURN

; Без аргументов. EAX = 1 при повороте. Вращение на месте по часовой.
rotatePiece:
    mov r8d, [activeShape]
    lea eax, [r8 + 1]
    and eax, 3
    and r8d, ~3
    or r8d, eax
    mov ecx, [activeX]
    mov edx, [activeY]
    jmp tryPlace

; Без аргументов и результата. На один ряд вниз или закрепление.
PROC stepDown
    mov ecx, [activeX]
    mov edx, [activeY]
    inc edx
    mov r8d, [activeShape]
    call tryPlace
    test eax, eax
    jnz .done
    call lockPiece
.done:
    RETURN

; Без аргументов и результата. Спускает фигуру до упора и закрепляет.
PROC dropPiece
.fall:
    mov ecx, [activeX]
    mov edx, [activeY]
    inc edx
    mov r8d, [activeShape]
    call tryPlace
    test eax, eax
    jnz .fall
    call lockPiece
    RETURN

; Без аргументов и результата. Переплавка в горизонтальное домино.
PROC remeltPiece
    cmp dword [charges], 0
    je .done
    mov eax, [activeShape]
    shr eax, 2
    cmp eax, DOMINO
    je .done
    mov ecx, [activeX]
    mov edx, [activeY]
    mov r8d, DOMINO * 4
    call tryPlace
    test eax, eax
    jz .done
    dec dword [charges]
.done:
    RETURN

; Без аргументов и результата. Закрепляет фигуру, начисляет очки и спавнит следующую.
PROC lockPiece
    lea rcx, [board]
    mov edx, 1
    call paintPiece
    call clearRows
    imul edx, eax, POINTS_PER_ROW
    add [score], edx
    add [rowsTowardCharge], eax
.charge:
    cmp dword [rowsTowardCharge], ROWS_PER_CHARGE
    jb .spawn
    sub dword [rowsTowardCharge], ROWS_PER_CHARGE
    inc dword [charges]
    jmp .charge
.spawn:
    call spawnPiece
    RETURN

; RCX = поле назначения, DL = значение клетки. Результата нет.
; Записывает заведомо допустимую активную фигуру в указанное поле.
paintPiece:
    imul r10d, [activeY], BOARD_WIDTH
    add r10d, [activeX]
    movsxd r10, r10d
    add rcx, r10
    mov r11d, [activeShape]
    shl r11d, ORIENTATION_SHIFT
    lea r8, [shapeTable]
    add r8, r11
.cell:
    movsx eax, byte [r8]
    test eax, eax
    js .done
    movzx r10d, byte [r8 + 1]
    imul r10d, BOARD_WIDTH
    add r10d, eax
    mov [rcx + r10], dl
    add r8, 2
    jmp .cell
.done:
    ret

; Без аргументов. EAX = число удалённых рядов.
; R8 читает ряды снизу вверх. R9 указывает, куда копировать неполный ряд.
; R11D хранит исходную координату y для уведомления интерфейса.
clearRows:
    xor eax, eax
    lea rdx, [board]
    lea r8, [rdx + BOARD_SIZE - BOARD_WIDTH]
    mov r9, r8
    mov r11d, BOARD_HEIGHT - 1
.row:
    xor ecx, ecx
.check:
    cmp byte [r8 + rcx], 0
    je .keep
    inc ecx
    cmp ecx, BOARD_WIDTH
    jb .check
    lea r10, [clearedRows]
    test eax, eax
    jnz .mark
    ; Начинаем новую маску при первом полном ряде. Ход без очистки
    ; сохраняет предыдущее событие до его обработки интерфейсом.
    mov ecx, BOARD_HEIGHT
.clearFlags:
    dec ecx
    mov byte [r10 + rcx], 0
    jnz .clearFlags
    mov byte [rowClearEvent], ROW_EVENT_CLEARED
.mark:
    mov byte [r10 + r11], 1
    inc eax
    jmp .previous
.keep:
    cmp r8, r9
    je .kept
    xor ecx, ecx
.copy:
    mov r10b, [r8 + rcx]
    mov [r9 + rcx], r10b
    inc ecx
    cmp ecx, BOARD_WIDTH
    jb .copy
.kept:
    sub r9, BOARD_WIDTH
.previous:
    sub r8, BOARD_WIDTH
    dec r11d
    jns .row
    add r9, BOARD_WIDTH
.clearTop:
    cmp rdx, r9
    jae .done
    mov byte [rdx], 0
    inc rdx
    jmp .clearTop
.done:
    ret

; Без аргументов. EAX = результат вывода кадра.
PROC drawFrame
    lea rcx, [frameTemplate]
    lea rdx, [frame]
    mov r8d, FRAME_BYTES
    call copyBytes
    call composeDisplayBoard
    call drawField
    call drawConsolePreview
    mov ecx, [score]
    lea rdx, [frame + SCORE_OFFSET]
    call writeNumber
    mov ecx, [charges]
    lea rdx, [frame + CHARGES_OFFSET]
    call writeNumber

    lea rcx, [playingText]
    cmp byte [paused], 0
    je .over
    lea rcx, [pausedText]
.over:
    cmp byte [gameOver], 0
    je .status
    lea rcx, [overText]
.status:
    lea rdx, [frame + STATUS_OFFSET]
    mov r8d, 9 * 2
    call copyBytes
    lea rdx, [frame]
    mov r8d, FRAME_BYTES / 2
    call writeConsoleText
    RETURN

; Без аргументов и результата. Создаёт общую копию поля для отрисовки.
PROC composeDisplayBoard
    lea rcx, [board]
    lea rdx, [displayBoard]
    mov r8d, BOARD_SIZE
    call copyBytes
    cmp byte [gameOver], 0
    jne .done
    lea rcx, [displayBoard]
    mov edx, 2
    call paintPiece
.done:
    RETURN

; Без аргументов и результата. Кодирует клетки временного поля в текст кадра.
drawField:
    lea r8, [displayBoard]
    lea r9, [frame + BOARD_OFFSET + 2]    ; после левой границы
    lea r10, [cellGlyphs]
    mov edx, BOARD_HEIGHT
.row:
    mov ecx, BOARD_WIDTH
.cell:
    movzx eax, byte [r8]
    mov eax, [r10 + rax * 4]
    mov [r9], eax
    inc r8
    add r9, 4
    dec ecx
    jnz .cell
    add r9, FRAME_ROW_BYTES - BOARD_WIDTH * 4
    dec edx
    jnz .row
    ret

; Без аргументов и результата. Подставляет имя и клетки стартовой ориентации.
PROC drawConsolePreview
    imul eax, [nextShape], 12
    lea rcx, [shapeNames]
    add rcx, rax
    lea rdx, [frame + NEXT_OFFSET]
    mov r8d, 12
    call copyBytes
    mov eax, [nextShape]
    shl eax, ORIENTATION_SHIFT + 2
    lea r8, [shapeTable]
    add r8, rax
    lea rdx, [frame + PREVIEW_OFFSET]
    mov r9d, [cellGlyphs + 8]
.cell:
    movsx eax, byte [r8]
    test eax, eax
    js .done
    movzx ecx, byte [r8 + 1]
    imul ecx, FRAME_ROW_BYTES
    lea eax, [rcx + rax * 4]
    mov [rdx + rax], r9d
    add r8, 2
    jmp .cell
.done:
    RETURN

; ECX = число, RDX = начало десяти позиций UTF-16. Результата нет.
; Пишет десятичное число справа налево, включая одну цифру для нуля.
writeNumber:
    lea r8, [rdx + 18]
    mov eax, ecx
    mov ecx, 10
.digit:
    xor edx, edx
    div ecx
    add edx, '0'
    mov [r8], dx
    sub r8, 2
    test eax, eax
    jnz .digit
    ret

; RCX = источник, RDX = назначение, R8D = число байтов. Результата нет.
copyBytes:
    xor eax, eax
.byte:
    cmp eax, r8d
    jae .done
    mov r9b, [rcx + rax]
    mov [rdx + rax], r9b
    inc eax
    jmp .byte
.done:
    ret

; RDX = текст UTF-16, R8D = число кодовых единиц. EAX = статус WriteConsoleW.
PROC writeConsoleText
    mov rcx, [outputHandle]
    lea r9, [charsWritten]
    mov qword [rsp + 32], 0
    call WriteConsoleW
    RETURN

section .xdata rdata align=4
stackUnwind:
    db 1, start.prologEnd - start, 1, 0
    db start.prologEnd - start, ((STACK_FRAME - 8) / 8) << 4 | 2  ; UWOP_ALLOC_SMALL
    dw 0
