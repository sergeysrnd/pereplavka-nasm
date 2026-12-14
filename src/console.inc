; Консольный интерфейс. Ядро и макросы PROC / RETURN объявлены в game.asm.
extern GetConsoleScreenBufferInfo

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
FOCUS_EVENT              equ 0x0010
SIZE_RECHECK_MS          equ 250

; SMALL_RECT srWindow в CONSOLE_SCREEN_BUFFER_INFO. Границы включительные.
WINDOW_LEFT    equ 10
WINDOW_TOP     equ 12
WINDOW_RIGHT   equ 14
WINDOW_BOTTOM  equ 16
SCREEN_INFO_SIZE equ 22

; Шаблон кадра в UTF-16. Рамка, подписи и пробелы остаются на месте.
%define U(x) __?utf16?__(x)
%assign PANEL_COLUMNS 22
%assign FIELD_COLUMNS BOARD_WIDTH * 2 + 2
%assign PANEL_X FIELD_COLUMNS + 4
%assign FRAME_COLUMNS PANEL_X + PANEL_COLUMNS
%if FRAME_COLUMNS < 45                     ; нижняя строка с подсказками
    %assign FRAME_COLUMNS 45
%endif
FRAME_ROW_BYTES equ (FRAME_COLUMNS + 2) * 2  ; включая CR и LF
%assign BODY_ROWS BOARD_HEIGHT + 1
%if BODY_ROWS < 19
    %assign BODY_ROWS 19
%endif
%assign FRAME_ROWS BODY_ROWS + 4            ; заголовок, рамка и подсказки
%defstr COLUMN_TEXT FRAME_COLUMNS
%defstr ROW_TEXT FRAME_ROWS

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
        dw U("Счёт")
    %elif %1 = 1
        dw U("Рекорд")
    %elif %1 = 2
        dw U("Уровень")
    %elif %1 = 3
        dw U("Рядов")
    %elif %1 = 5
        dw U("Следующие фигуры")
    %elif %1 = 10
        dw U("Заряды")
    %elif %1 = 11
        dw U("Ряды к заряду    ")
        PROGRESS_OFFSET equ $ - frameTemplate
        dw '0', '/', '0' + ROWS_PER_CHARGE
    %elif %1 = 18
        dw U(".. Тень приземления")
    %endif
    END_ROW %%rowStart
%endmacro

; Запись занимает всю ширину панели, чтобы варианты заменяли друг друга.
%macro PANEL_TEXT 2
%1: dw U(%2)
    times PANEL_COLUMNS - ($ - %1) / 2 dw ' '
%endmacro

section .rdata
enterScreen dw 27, U("[?1049h"), 27, U("[?25l")
enterLength equ ($ - enterScreen) / 2
leaveScreen dw 27, U("[?25h"), 27, U("[?1049l")
leaveLength equ ($ - leaveScreen) / 2
consoleError db 'Console I/O failed. Start game.exe in an interactive Windows console.', 13, 10
consoleErrorLength equ $ - consoleError

sizeNotice:
    dw 27, U("[2J"), 27, U("[H")
noticePrefixLength equ ($ - sizeNotice) / 2
    dw U(COLUMN_TEXT), U("×"), U(ROW_TEXT), U(" · Увеличьте окно")
noticeLength equ ($ - sizeNotice) / 2 - noticePrefixLength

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
    dw U("← → сдвиг   ↑ поворот   ↓ вниз   Пробел сброс"), 13, 10
    dw U("C переплавка   P пауза   R заново   Esc выход")
FRAME_BYTES equ $ - frameTemplate
BOARD_OFFSET equ frameHomeBytes + 2 * FRAME_ROW_BYTES
%define PANEL_AT(row) (BOARD_OFFSET + (row) * FRAME_ROW_BYTES + PANEL_X * 2)
PREVIEW_OFFSET equ PANEL_AT(6)

PANEL_TEXT playingText, "Идёт игра"
PANEL_TEXT pausedText,  "Пауза · P продолжить"
PANEL_TEXT overText,    "Партия окончена · R"
PANEL_TEXT soundOnText, "M  Звук включён"
PANEL_TEXT soundOffText,"M  Звук выключен"

; Индекс сообщения совпадает с remeltStatus из игрового ядра.
PANEL_TEXT remeltMessages, " "
PANEL_TEXT remeltDoneText, "Домино готово"
PANEL_TEXT noChargeText,   "Нет заряда"
PANEL_TEXT isDominoText,   "Уже домино"
PANEL_TEXT noRoomText,     "Нет места для домино"
cellGlyphs dw ' ', ' ', '#', '#', '[', ']', '.', '.'

section .bss
alignb 8
inputHandle     resq 1
outputHandle    resq 1
inputMode       resd 1
outputMode      resd 1
eventsRead      resd 1
charsWritten    resd 1
inputConfigured resb 1
outputConfigured resb 1
consoleTooSmall resb 1
alignb 4
consoleWidth    resd 1
screenInfo      resb SCREEN_INFO_SIZE
alignb 4
inputRecords    resb INPUT_BATCH * INPUT_RECORD_SIZE
frame           resb FRAME_BYTES

section .text
; Точка входа. Временная блокировка при маленьком окне независима от P.
PROC start
    call setupConsole
    test eax, eax
    jz .error
    call initGameServices
    call resetGame
    call checkConsoleSize
    test eax, eax
    jz .error

.loop:
    cmp byte [dirty], 0
    je .wait
    call drawFrame
    test eax, eax
    jz .error
    mov byte [dirty], 0
.wait:
    call waitForInput
    mov [rsp + 40], eax
    call checkConsoleSize
    test eax, eax
    jz .error
    mov eax, [rsp + 40]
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
    cmp byte [consoleTooSmall], 0
    jne .services
    call advanceGravity
.services:
    call updateGameServices
    jmp .loop

.finish:
    call closeGameServices
    call restoreConsole
    xor ecx, ecx
    call ExitProcess
    int3
.error:
    call closeGameServices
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

; Без аргументов. EAX = успех. Измеряем видимую часть, а не весь буфер.
PROC checkConsoleSize
    mov rcx, [outputHandle]
    lea rdx, [screenInfo]
    call GetConsoleScreenBufferInfo
    test eax, eax
    jz .done
    movzx eax, word [screenInfo + WINDOW_RIGHT]
    movzx ecx, word [screenInfo + WINDOW_LEFT]
    sub eax, ecx
    inc eax
    mov [consoleWidth], eax
    cmp eax, FRAME_COLUMNS
    jb .small
    movzx eax, word [screenInfo + WINDOW_BOTTOM]
    movzx ecx, word [screenInfo + WINDOW_TOP]
    sub eax, ecx
    inc eax
    cmp eax, FRAME_ROWS
    jb .small
    cmp byte [consoleTooSmall], 0
    je .success
    mov byte [consoleTooSmall], 0
    mov byte [dirty], 1
    call resetFallTimer                 ; даём полный интервал после восстановления
    jmp .success
.small:
    cmp byte [consoleTooSmall], 0
    jne .success
    mov byte [consoleTooSmall], 1
    mov byte [dirty], 1
    call clearKeys
.success:
    mov eax, 1
.done:
    RETURN

; Без аргументов. EAX = результат WaitForSingleObject.
; При нехватке места опрашиваем размер даже без события изменения буфера.
PROC waitForInput
    mov edx, SIZE_RECHECK_MS
    cmp byte [consoleTooSmall], 0
    jne .wait
    mov edx, INFINITE
    cmp byte [paused], 0
    jne .wait
    cmp byte [gameOver], 0
    jne .feedback
    call GetTickCount64
    mov rdx, [nextFall]
    sub rdx, rax
    jg .feedback
    xor edx, edx
.feedback:
    cmp byte [remeltStatus], 0
    je .wait
    mov eax, 100                       ; вовремя убрать короткую подсказку
    cmp edx, eax
    cmova edx, eax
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
    cmp word [rcx], FOCUS_EVENT
    je clearKeys                       ; отпускание могло уйти другому окну
    cmp word [rcx], WINDOW_BUFFER_SIZE_EVENT
    jne .done
    mov byte [dirty], 1
.done:
    ret
.key:
    mov edx, [rcx + KEY_DOWN_OFFSET]
    movzx r8d, word [rcx + REPEAT_COUNT_OFFSET]
    movzx ecx, word [rcx + VIRTUAL_KEY_OFFSET]
    cmp byte [consoleTooSmall], 0
    je handleKeyRepeat
    cmp ecx, VK_ESCAPE
    je handleKeyRepeat
    ret

; Десять цифр справа в строке боковой панели.
%macro PANEL_NUMBER 2
    mov ecx, [%2]
    lea rdx, [frame + PANEL_AT(%1) + (PANEL_COLUMNS - 10) * 2]
    call writeNumber
%endmacro

; Без аргументов. EAX = результат вывода кадра.
PROC drawFrame
    cmp byte [consoleTooSmall], 0
    je .full
    mov r8d, [consoleWidth]
    mov eax, noticeLength
    cmp r8d, eax
    cmova r8d, eax
    add r8d, noticePrefixLength
    lea rdx, [sizeNotice]
    call writeConsoleText
    jmp .done
.full:
    lea rcx, [frameTemplate]
    lea rdx, [frame]
    mov r8d, FRAME_BYTES
    call copyBytes
    call composeDisplayBoard
    call drawField
    mov ecx, [nextShape]
    lea rdx, [frame + PREVIEW_OFFSET]
    call drawConsolePreview
    mov ecx, [previewTail]
    lea rdx, [frame + PREVIEW_OFFSET + 8 * 2]
    call drawConsolePreview
    mov ecx, [previewTail + 4]
    lea rdx, [frame + PREVIEW_OFFSET + 16 * 2]
    call drawConsolePreview

    PANEL_NUMBER 0, score
    PANEL_NUMBER 1, highScore
    PANEL_NUMBER 2, level
    PANEL_NUMBER 3, totalRows
    PANEL_NUMBER 10, charges
    mov eax, [rowsTowardCharge]
    add eax, '0'
    mov [frame + PROGRESS_OFFSET], ax

    movzx eax, byte [remeltStatus]
    imul eax, PANEL_COLUMNS * 2
    lea rcx, [remeltMessages]
    add rcx, rax
    lea rdx, [frame + PANEL_AT(12)]
    mov r8d, PANEL_COLUMNS * 2
    call copyBytes
    lea rcx, [soundOnText]
    cmp byte [soundEnabled], 0
    jne .sound
    lea rcx, [soundOffText]
.sound:
    lea rdx, [frame + PANEL_AT(14)]
    mov r8d, PANEL_COLUMNS * 2
    call copyBytes
    lea rcx, [playingText]
    cmp byte [paused], 0
    je .over
    lea rcx, [pausedText]
.over:
    cmp byte [gameOver], 0
    je .status
    lea rcx, [overText]
.status:
    lea rdx, [frame + PANEL_AT(16)]
    mov r8d, PANEL_COLUMNS * 2
    call copyBytes
    lea rdx, [frame]
    mov r8d, FRAME_BYTES / 2
    call writeConsoleText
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

; ECX = тип фигуры, RDX = место в кадре. Рисует стартовую ориентацию.
drawConsolePreview:
    mov eax, ecx
    shl eax, ORIENTATION_SHIFT + 2
    lea r8, [shapeTable]
    add r8, rax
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
    ret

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

; RDX = текст UTF-16, R8D = число кодовых единиц. EAX = статус WriteConsoleW.
PROC writeConsoleText
    mov rcx, [outputHandle]
    lea r9, [charsWritten]
    mov qword [rsp + 32], 0
    call WriteConsoleW
    RETURN
