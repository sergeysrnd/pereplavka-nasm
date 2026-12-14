bits 64
default rel
%include "layout.inc"

global start
global resetGame, advanceGravity, handleKey, handleKeyRepeat, clearKeys, togglePause
global composeDisplayBoard, copyBytes, displayBoard, shapeTable
global score, charges, nextShape, paused, gameOver, dirty, quitRequested
global clearedRows, rowClearEvent
global level, totalRows, rowsTowardCharge, previewTail, findLandingY
extern GetStdHandle, GetConsoleMode, SetConsoleMode
extern ReadConsoleInputW, WriteConsoleW, WriteFile, WaitForSingleObject
extern GetTickCount64, QueryPerformanceCounter, ExitProcess

; Настройки игры
FALL_MS             equ 650
ROWS_PER_LEVEL      equ 10
LEVEL_STEP_MS       equ 50
MIN_FALL_MS         equ 150
POINTS_PER_ROW      equ 100
SPAWN_X             equ (BOARD_WIDTH - 2) / 2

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

section .bss
nextFall        resq 1
activeX         resd 1
activeY         resd 1
activeShape     resd 1      ; номер фигуры * 4 + ориентация
nextShape       resd 1      ; номер фигуры
previewTail     resd 2      ; вторая и третья фигуры в очереди
randomState     resd 1      ; состояние генератора, ноль до первого запуска
bagIndex        resd 1      ; индекс следующей фигуры в shapeBag
score           resd 1
totalRows       resd 1
level           resd 1
fallInterval    resd 1      ; миллисекунды до очередного шага
charges         resd 1
rowsTowardCharge resd 1
quitRequested   resb 1
paused          resb 1
gameOver        resb 1
dirty           resb 1
keysHeld        resb 256    ; для действий, выполняемых один раз за нажатие
shapeBag        resb SHAPE_COUNT  ; одна запись каждого типа
board           resb BOARD_SIZE  ; 0 — пусто, 1 — закреплённая клетка
displayBoard    resb BOARD_SIZE  ; 2 — активная клетка, 3 — проекция
clearedRows     resb BOARD_HEIGHT  ; 1 — исходный ряд с координатой y был полным
rowClearEvent   resb 1             ; метки действительны при ROW_EVENT_CLEARED

section .text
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
    cmp eax, 'M'
    je .mute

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
.mute:
    xor byte [soundEnabled], 1
    mov byte [soundEvent], 6
    mov byte [dirty], 1
    ret

; Без аргументов и результата. Используется клавишей P и кнопкой окна.
PROC togglePause
    cmp byte [gameOver], 0
    jne .done
    call updateGameEffects     ; учесть время до смены режима
    xor byte [paused], 1
    mov byte [dirty], 1
    call resetFallTimer
.done:
    RETURN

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
    mov [totalRows], eax
    mov dword [level], 1
    mov dword [fallInterval], FALL_MS
    mov [charges], eax
    mov [rowsTowardCharge], eax
    mov [paused], al
    mov [gameOver], al
    mov [soundEvent], al
    mov [effectKind], al
    mov [remeltStatus], al
    mov byte [rowClearEvent], ROW_EVENT_RESET
    mov dword [bagIndex], SHAPE_COUNT   ; новая партия начинает с новой пятёрки
    call drawNextShape
    mov [nextShape], eax
    call drawNextShape
    mov [previewTail], eax
    call drawNextShape
    mov [previewTail + 4], eax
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
    call advancePreview
    mov [nextShape], eax
    mov byte [dirty], 1
    call resetFallTimer
    RETURN

; Без аргументов. EAX = новый первый номер предпросмотра.
; Очередь сдвигается ровно один раз, даже на границе двух пятёрок.
PROC advancePreview
    call drawNextShape
    mov r9d, [previewTail]
    mov r10d, [previewTail + 4]
    mov [previewTail], r10d
    mov [previewTail + 4], eax
    mov eax, r9d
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
    mov ecx, [fallInterval]
    add rax, rcx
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
    mov ecx, [fallInterval]
    add rax, rcx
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

; Без аргументов. EAX = последняя допустимая строка. Поле и фигура
; остаются прежними. canPlace сохраняет ECX, EDX и R8D.
PROC findLandingY
    mov ecx, [activeX]
    mov edx, [activeY]
    mov r8d, [activeShape]
.fall:
    inc edx
    call canPlace
    test eax, eax
    jnz .fall
    lea eax, [rdx - 1]
    RETURN

; Без аргументов и результата. Закрепляет фигуру там, где видна тень.
PROC dropPiece
    call findLandingY
    mov [activeY], eax
    call lockPiece
    RETURN

; Без аргументов и результата. Переплавка в горизонтальное домино.
PROC remeltPiece
    call updateGameEffects
    mov byte [dirty], 1
    mov dword [feedbackLeft], REMELT_MS
    mov byte [soundEvent], 5
    mov byte [remeltStatus], 2
    cmp dword [charges], 0
    je .done
    mov byte [remeltStatus], 3
    mov eax, [activeShape]
    shr eax, 2
    cmp eax, DOMINO
    je .done
    mov byte [remeltStatus], 4
    mov ecx, [activeX]
    mov edx, [activeY]
    mov r8d, DOMINO * 4
    call tryPlace
    test eax, eax
    jz .done
    dec dword [charges]
    mov byte [remeltStatus], 1
    mov byte [soundEvent], 3
    mov ecx, 2
    call startPieceEffect
.done:
    RETURN

; Без аргументов и результата. Закрепляет фигуру, начисляет очки и спавнит следующую.
PROC lockPiece
    lea rcx, [board]
    mov edx, 1
    call paintPiece
    call clearRows
    test eax, eax
    jnz .cleared
    mov byte [soundEvent], 1
    mov ecx, 1
    call startPieceEffect
    jmp .spawn
.cleared:
    mov byte [effectKind], 0      ; после сдвига рядов старые координаты устарели
    mov byte [soundEvent], 2
    call awardRows
.spawn:
    call spawnPiece
    cmp byte [gameOver], 0
    je .done
    mov byte [soundEvent], 4
.done:
    RETURN

; EAX = число рядов за ход. За первый ряд 100, за каждый следующий
; в том же ходе ещё на 100 больше. За 1 / 2 / 3 ряда получаем 100 / 300 / 600.
PROC awardRows
    add [totalRows], eax
    add [rowsTowardCharge], eax
    lea edx, [rax + 1]
    imul eax, edx
    shr eax, 1
    imul eax, POINTS_PER_ROW
    add [score], eax
    call noteHighScore
.charge:
    cmp dword [rowsTowardCharge], ROWS_PER_CHARGE
    jb .speed
    sub dword [rowsTowardCharge], ROWS_PER_CHARGE
    inc dword [charges]
    jmp .charge
.speed:
    mov eax, [totalRows]
    xor edx, edx
    mov ecx, ROWS_PER_LEVEL
    div ecx
    lea edx, [rax + 1]
    mov [level], edx
    imul eax, LEVEL_STEP_MS
    mov edx, FALL_MS
    sub edx, eax
    mov ecx, MIN_FALL_MS
    cmp edx, ecx
    cmovl edx, ecx
    mov [fallInterval], edx
    RETURN

; RCX = поле назначения, DL = значение клетки. Результата нет.
; Записывает заведомо допустимую активную фигуру в указанное поле.
paintPiece:
    mov r8d, [activeY]
; RCX = поле, DL = значение, R8D = строка фигуры или её проекции.
paintPieceAtY:
    imul r10d, r8d, BOARD_WIDTH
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

; Без аргументов и результата. Создаёт общую копию поля для отрисовки.
PROC composeDisplayBoard
    lea rcx, [board]
    lea rdx, [displayBoard]
    mov r8d, BOARD_SIZE
    call copyBytes
    cmp byte [gameOver], 0
    jne .done
    call findLandingY
    mov r8d, eax
    lea rcx, [displayBoard]
    mov edx, 3
    call paintPieceAtY          ; активные клетки рисуем поверх тени
    lea rcx, [displayBoard]
    mov edx, 2
    call paintPiece
.done:
    RETURN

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

section .xdata rdata align=4
stackUnwind:
    db 1, start.prologEnd - start, 1, 0
    db start.prologEnd - start, ((STACK_FRAME - 8) / 8) << 4 | 2  ; UWOP_ALLOC_SMALL
    dw 0

%include "effects.inc"
%include "services.inc"
%include "console.inc"
