; Проверяем таймер подсветки и геометрию GUI без создания окна.
%include "gui.asm"

global testGuiTimingStart
extern GetStdHandle, WriteFile

GUI_TEST_FRAME         equ 72
GUI_TEST_MESSAGE       equ 40
GUI_TEST_MESSAGE_LEN   equ 48
GUI_TEST_EXIT          equ 52
GUI_TEST_PREVIOUS_TICK equ 56
GUI_TEST_AGE           equ ROW_FLASH_MS / 4
GUI_TEST_STEP          equ ROW_FLASH_MS / 10
GUI_TEST_STDOUT        equ -11

%macro GUI_TEST_MESSAGE_TEXT 2
%1: db %2, 13, 10
%1.len equ $ - %1
%endmacro

%macro GUI_TEST_REPORT 2
    lea rax, [%1]
    mov [rsp + GUI_TEST_MESSAGE], rax
    mov dword [rsp + GUI_TEST_MESSAGE_LEN], %1.len
    mov dword [rsp + GUI_TEST_EXIT], %2
%endmacro

section .rdata
GUI_TEST_MESSAGE_TEXT guiTimingPassed, "PASS GUI row flash timing and window fit"
GUI_TEST_MESSAGE_TEXT guiSnapshotFailed, "FAIL GUI row flash snapshot"
GUI_TEST_MESSAGE_TEXT guiPauseFailed, "FAIL GUI row flash paused interval"
GUI_TEST_MESSAGE_TEXT guiResumeFailed, "FAIL GUI row flash resume"
GUI_TEST_MESSAGE_TEXT guiResetFailed, "FAIL GUI row flash reset"
GUI_TEST_MESSAGE_TEXT guiExpireFailed, "FAIL GUI row flash expiration and erase"
GUI_TEST_MESSAGE_TEXT guiFitFailed, "FAIL GUI initial bounds at 125% on a 1366x768 display"
align 4
; На дисплее 1366x768 панель задач занимает 40 физических пикселей.
testSmallWorkArea dd 0, 0, 1366, 728

section .bss
testGuiBytesWritten resd 1

section .text
; Точка входа теста. Завершает процесс с 0 при успехе и номером проверки при ошибке.
testGuiTimingStart:
    sub rsp, GUI_TEST_FRAME
.prologEnd:
    GUI_TEST_REPORT guiSnapshotFailed, 1
    lea r10, [clearedRows]
    lea r11, [rowFlashRows]
    xor ecx, ecx
.seedRows:
    mov byte [r10 + rcx], 0
    mov byte [r11 + rcx], 1
    inc ecx
    cmp ecx, BOARD_HEIGHT
    jb .seedRows
    mov byte [clearedRows], 1
    mov byte [clearedRows + BOARD_HEIGHT - 1], 1
    mov byte [paused], 0
    mov byte [rowFlashWasPaused], 1
    mov dword [rowFlashAge], GUI_TEST_AGE
    mov byte [dirty], 0
    mov byte [rowClearEvent], ROW_EVENT_CLEARED
    call updateRowFlash
    cmp byte [rowClearEvent], ROW_EVENT_NONE
    jne .report
    cmp dword [rowFlashAge], 0
    jne .report
    cmp byte [rowFlashWasPaused], 0
    jne .report
    cmp byte [dirty], 1
    jne .report
    ; Ядро может переиспользовать свой буфер сразу после снимка.
    mov byte [clearedRows], 0
    mov byte [clearedRows + BOARD_HEIGHT - 1], 0
    cmp byte [rowFlashRows], 1
    jne .report
    cmp byte [rowFlashRows + BOARD_HEIGHT - 1], 1
    jne .report
    lea r11, [rowFlashRows]
    mov ecx, 1
.checkMiddle:
    cmp ecx, BOARD_HEIGHT - 1
    jae .pause
    cmp byte [r11 + rcx], 0
    jne .report
    inc ecx
    jmp .checkMiddle

.pause:
    GUI_TEST_REPORT guiPauseFailed, 2
    mov dword [rowFlashAge], GUI_TEST_AGE
    mov byte [rowFlashWasPaused], 1
    mov byte [paused], 1
    mov byte [dirty], 0
    call GetTickCount64
    sub rax, ROW_FLASH_MS * 2
    mov [rowFlashLastTick], rax
    mov [rsp + GUI_TEST_PREVIOUS_TICK], rax
    call updateRowFlash
    cmp dword [rowFlashAge], GUI_TEST_AGE
    jne .report
    cmp byte [rowFlashWasPaused], 1
    jne .report
    cmp byte [dirty], 0
    jne .report
    mov rax, [rowFlashLastTick]
    sub rax, [rsp + GUI_TEST_PREVIOUS_TICK]
    cmp rax, ROW_FLASH_MS * 2
    jb .report

    GUI_TEST_REPORT guiResumeFailed, 3
    mov byte [paused], 0
    ; Первое обновление после снятия паузы пропускает прошедший интервал.
    call GetTickCount64
    sub rax, ROW_FLASH_MS * 2
    mov [rowFlashLastTick], rax
    call updateRowFlash
    cmp dword [rowFlashAge], GUI_TEST_AGE
    jne .report
    cmp byte [rowFlashWasPaused], 0
    jne .report
    cmp byte [dirty], 0
    jne .report
    ; Следующее обновление считает время. Берём фактический тик из процедуры,
    ; чтобы проверка не зависела от точности часов или задержки планировщика.
    call GetTickCount64
    sub rax, GUI_TEST_STEP
    mov [rowFlashLastTick], rax
    mov [rsp + GUI_TEST_PREVIOUS_TICK], rax
    call updateRowFlash
    mov rax, [rowFlashLastTick]
    sub rax, [rsp + GUI_TEST_PREVIOUS_TICK]
    cmp rax, GUI_TEST_STEP
    jb .report
    add rax, GUI_TEST_AGE
    mov ecx, ROW_FLASH_MS
    cmp rax, rcx
    cmova rax, rcx
    cmp [rowFlashAge], eax
    jne .report
    cmp byte [dirty], 1
    jne .report

    GUI_TEST_REPORT guiResetFailed, 4
    mov byte [rowClearEvent], ROW_EVENT_RESET
    mov dword [rowFlashAge], GUI_TEST_AGE
    mov byte [dirty], 0
    call updateRowFlash
    cmp byte [rowClearEvent], ROW_EVENT_NONE
    jne .report
    cmp dword [rowFlashAge], ROW_FLASH_MS
    jne .report
    cmp byte [dirty], 1
    jne .report

    GUI_TEST_REPORT guiExpireFailed, 5
    mov dword [rowFlashAge], ROW_FLASH_MS - 1
    mov byte [dirty], 0
    call GetTickCount64
    sub rax, ROW_FLASH_MS
    mov [rowFlashLastTick], rax
    call updateRowFlash
    cmp dword [rowFlashAge], ROW_FLASH_MS
    jne .report
    cmp byte [dirty], 1
    jne .report
    mov byte [dirty], 0
    call updateRowFlash
    cmp byte [dirty], 0
    jne .report

    GUI_TEST_REPORT guiFitFailed, 6
    mov ecx, 120                       ; 125% от исходных 96 DPI
    lea rdx, [testSmallWorkArea]
    mov r8d, 16                        ; ширина рамки в пикселях
    mov r9d, 39                        ; высота рамки и заголовка
    call fitInitialWindow
    cmp dword [windowRect + RECT_LEFT], 323
    jne .report
    cmp dword [windowRect + RECT_TOP], 0
    jne .report
    cmp dword [windowRect + RECT_RIGHT], 1043
    jne .report
    cmp dword [windowRect + RECT_BOTTOM], 728
    jne .report

    GUI_TEST_REPORT guiTimingPassed, 0
.report:
    mov ecx, GUI_TEST_STDOUT
    call GetStdHandle
    mov rcx, rax
    mov rdx, [rsp + GUI_TEST_MESSAGE]
    mov r8d, [rsp + GUI_TEST_MESSAGE_LEN]
    lea r9, [testGuiBytesWritten]
    mov qword [rsp + 32], 0
    call WriteFile
    mov ecx, [rsp + GUI_TEST_EXIT]
    call ExitProcess
    int3
.end:

section .pdata rdata align=4
    dd testGuiTimingStart wrt ..imagebase, testGuiTimingStart.end wrt ..imagebase, testGuiTimingUnwind wrt ..imagebase

section .xdata rdata align=4
testGuiTimingUnwind:
    db 1, testGuiTimingStart.prologEnd - testGuiTimingStart, 1, 0
    db testGuiTimingStart.prologEnd - testGuiTimingStart, ((GUI_TEST_FRAME - 8) / 8) << 4 | 2
    dw 0
