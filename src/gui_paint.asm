bits 64
default rel

%include "layout.inc"

global paintWindow
extern composeDisplayBoard, displayBoard, shapeTable, nextShape
extern score, charges, paused, gameOver
extern rowFlashRows, rowFlashAge
extern fitGuiViewport
extern BeginPaint, EndPaint, GetClientRect
extern CreateCompatibleDC, CreateCompatibleBitmap, SelectObject
extern DeleteObject, DeleteDC, StretchBlt, PatBlt, SetStretchBltMode, SetBrushOrgEx
extern GetStockObject, SetDCBrushColor, SaveDC, RestoreDC
extern ExcludeClipRect, SetMapMode, SetWindowExtEx, SetViewportExtEx, SetViewportOrgEx
extern CreateFontIndirectW, SetBkMode, SetTextColor, SetTextAlign, TextOutW

; COLORREF хранит красный компонент в младшем байте.
%define RGB(r,g,b) ((r) | ((g) << 8) | ((b) << 16))
C_BACKGROUND   equ RGB(20,27,33)
C_LETTERBOX    equ RGB(16,22,28)
C_FRAME        equ RGB(56,73,83)
C_CARD         equ RGB(31,42,51)
C_CARD_INSET   equ RGB(18,27,34)
C_GRID         equ RGB(19,28,35)
C_EMPTY        equ RGB(29,40,49)
C_FIXED        equ RGB(80,116,125)
C_FIXED_LIGHT  equ RGB(118,158,165)
C_ACTIVE       equ RGB(200,135,82)
C_ACTIVE_LIGHT equ RGB(245,184,122)
C_TEXT         equ RGB(239,244,245)
C_MUTED        equ RGB(165,182,192)
C_BUTTON       equ RGB(43,61,72)
C_BUTTON_PAUSE equ RGB(139,87,46)
C_BUTTON_OFF   equ RGB(34,45,54)

DC_BRUSH      equ 18
HALFTONE      equ 4
MM_ANISOTROPIC equ 8
TRANSPARENT   equ 1
TA_CENTER     equ 6
TA_RIGHT      equ 2
SRCCOPY       equ 0x00CC0020
PATCOPY       equ 0x00F00021
PREVIEW_CELL  equ 22
PREVIEW_Y     equ 229
PREVIEW_H     equ 77
OVERLAY_X     equ GUI_BOARD_X + 10
OVERLAY_Y     equ GUI_BOARD_Y + GUI_BOARD_H / 2 - 62
OVERLAY_W     equ GUI_BOARD_W - 20

; Запись unwind соответствует единственной инструкции sub rsp в прологе.
%macro PROC 2
%1:
    sub rsp, %2
.prologEnd:
    [section .pdata rdata align=4]
    dd %1 wrt ..imagebase, %1.end wrt ..imagebase, %%unwind wrt ..imagebase
    [section .xdata rdata align=4]
%%unwind:
    %if %2 <= 128
        db 1, %1.prologEnd - %1, 1, 0
        db %1.prologEnd - %1, ((%2 - 8) / 8) << 4 | 2
        dw 0
    %else
        db 1, %1.prologEnd - %1, 2, 0
        db %1.prologEnd - %1, 1
        dw %2 / 8
    %endif
    [section .text]
%endmacro

%macro RETURN 1
    add rsp, %1
    ret
.end:
%endmacro

%define U(s) __?utf16?__(s)
%macro TEXT 2
%1: dw U(%2)
%1.len equ ($ - %1) / 2
%endmacro

%macro FONT 2
    dd -%1, 0, 0, 0, %2
    db 0, 0, 0, 1, 0, 0, 5, 0 ; DEFAULT_CHARSET, CLEARTYPE_QUALITY
%%name:
    dw U("Segoe UI"), 0
    times 64 - ($ - %%name) db 0
%endmacro

section .rdata
    align 4
bodyFont:
    FONT 15, 500
displayFont:
    FONT 34, 700

tileColor dd C_EMPTY, C_FIXED, C_ACTIVE
tileEdge  dd C_GRID, C_FIXED_LIGHT, C_ACTIVE_LIGHT
rowFlashColors:
    dd C_ACTIVE_LIGHT, RGB(225,153,99), RGB(203,129,81), RGB(168,102,66)
    dd RGB(133,77,54), RGB(103,56,45), RGB(71,43,38), RGB(42,34,34)
ROW_FLASH_SHADES equ ($ - rowFlashColors) / 4

TEXT titleText, "Переплавка"
TEXT scoreText, "Счёт"
TEXT nextText, "Следующая фигура"
TEXT chargesText, "Заряды"
TEXT pauseText, "Пауза"
TEXT resumeText, "Продолжить"
TEXT restartText, "Новая игра"
TEXT pauseKey, "P"
TEXT restartKey, "R"
TEXT helpMoves, "← →  Сдвиг     ↑  Поворот"
TEXT helpDrop, "↓  Вниз     Пробел  Сброс"
TEXT helpOther, "C  Переплавка     Esc  Выход"
TEXT gameOverText, "Партия окончена"
TEXT resumeHelp, "Продолжить игру · P"
TEXT restartHelp, "Начать заново · R"

section .text
; RCX = HWND. Рисует логический кадр в памяти и переносит его в центральную
; область окна, сохраняя пропорции. При сбое буфера использует контекст окна.
PW_FRAME    equ 248  ; 88 байт для StretchBlt, затем локальные переменные
PW_HWND     equ 88
PW_HDC      equ 96
PW_BUFFER   equ 104
PW_BITMAP   equ 112
PW_PREVIOUS equ 120
PW_PAINT    equ 128  ; PAINTSTRUCT занимает 72 байта на x64
PW_CLIENT   equ 200  ; RECT клиентской области в пикселях
PW_VIEW     equ 216  ; RECT логического кадра в клиентской области
PW_BLITTED  equ 232
PROC paintWindow, PW_FRAME
    mov [rsp + PW_HWND], rcx
    lea rdx, [rsp + PW_PAINT]
    call BeginPaint
    mov [rsp + PW_HDC], rax
    test rax, rax
    jz .endPaint

    mov rcx, [rsp + PW_HWND]
    lea rdx, [rsp + PW_CLIENT]
    call GetClientRect
    test eax, eax
    jz .endPaint
    mov ecx, [rsp + PW_CLIENT + 8]       ; правый и нижний края от (0, 0)
    mov edx, [rsp + PW_CLIENT + 12]
    lea r8, [rsp + PW_VIEW]
    call fitGuiViewport
    mov rcx, [rsp + PW_HDC]
    lea rdx, [rsp + PW_CLIENT]
    lea r8, [rsp + PW_VIEW]
    call fillLetterbox
    mov eax, [rsp + PW_VIEW + 8]
    cmp eax, [rsp + PW_VIEW]
    jle .endPaint
    mov eax, [rsp + PW_VIEW + 12]
    cmp eax, [rsp + PW_VIEW + 4]
    jle .endPaint

    mov qword [rsp + PW_BITMAP], 0
    mov rcx, [rsp + PW_HDC]
    call CreateCompatibleDC
    mov [rsp + PW_BUFFER], rax
    test rax, rax
    jz .direct
    mov rcx, [rsp + PW_HDC]
    mov edx, GUI_CLIENT_W
    mov r8d, GUI_CLIENT_H
    call CreateCompatibleBitmap
    mov [rsp + PW_BITMAP], rax
    test rax, rax
    jz .direct
    mov rcx, [rsp + PW_BUFFER]
    mov rdx, rax
    call SelectObject
    test rax, rax
    jz .direct
    mov [rsp + PW_PREVIOUS], rax

    mov rcx, [rsp + PW_BUFFER]
    call drawScene
    mov rcx, [rsp + PW_HDC]
    mov edx, HALFTONE                   ; сохраняем детали текста при уменьшении
    call SetStretchBltMode
    mov rcx, [rsp + PW_HDC]
    xor edx, edx
    xor r8d, r8d
    xor r9d, r9d
    call SetBrushOrgEx
    mov rcx, [rsp + PW_HDC]
    mov edx, [rsp + PW_VIEW]
    mov r8d, [rsp + PW_VIEW + 4]
    mov r9d, [rsp + PW_VIEW + 8]
    sub r9d, edx                        ; ширина области вывода
    mov eax, [rsp + PW_VIEW + 12]
    sub eax, r8d                        ; высота области вывода
    mov [rsp + 32], eax
    mov rax, [rsp + PW_BUFFER]
    mov [rsp + 40], rax
    mov dword [rsp + 48], 0
    mov dword [rsp + 56], 0
    mov dword [rsp + 64], GUI_CLIENT_W
    mov dword [rsp + 72], GUI_CLIENT_H
    mov dword [rsp + 80], SRCCOPY
    call StretchBlt
    mov [rsp + PW_BLITTED], eax

    mov rcx, [rsp + PW_BUFFER]
    mov rdx, [rsp + PW_PREVIOUS]
    call SelectObject
    cmp dword [rsp + PW_BLITTED], 0
    jne .release

.direct:
    mov rcx, [rsp + PW_HDC]
    lea rdx, [rsp + PW_VIEW]
    call drawSceneDirect
.release:
    mov rcx, [rsp + PW_BUFFER]
    test rcx, rcx
    jz .endPaint
    call DeleteDC
    mov rcx, [rsp + PW_BITMAP]
    test rcx, rcx
    jz .endPaint
    call DeleteObject
.endPaint:
    mov rcx, [rsp + PW_HWND]
    lea rdx, [rsp + PW_PAINT]
    call EndPaint
    RETURN PW_FRAME

; RCX = HDC, RDX = RECT окна, R8 = RECT кадра. Красит поля по краям.
; Исключение кадра из clip region сохраняет его пиксели до StretchBlt.
LB_FRAME  equ 88
LB_HDC    equ 48
LB_CLIENT equ 56
LB_VIEW   equ 64
LB_SAVED  equ 72
PROC fillLetterbox, LB_FRAME
    mov rax, [rdx]
    cmp rax, [r8]
    jne .fill
    mov rax, [rdx + 8]
    cmp rax, [r8 + 8]
    je .done
.fill:
    mov [rsp + LB_HDC], rcx
    mov [rsp + LB_CLIENT], rdx
    mov [rsp + LB_VIEW], r8
    call SaveDC
    test eax, eax
    jz .done
    mov [rsp + LB_SAVED], eax
    mov rcx, [rsp + LB_HDC]
    mov rax, [rsp + LB_VIEW]
    mov edx, [rax]
    mov r8d, [rax + 4]
    mov r9d, [rax + 8]
    mov eax, [rax + 12]
    mov [rsp + 32], eax
    call ExcludeClipRect
    mov ecx, DC_BRUSH
    call GetStockObject
    mov rcx, [rsp + LB_HDC]
    mov rdx, rax
    call SelectObject
    mov rcx, [rsp + LB_HDC]
    xor edx, edx
    xor r8d, r8d
    mov rax, [rsp + LB_CLIENT]
    mov r9d, [rax + 8]
    mov eax, [rax + 12]
    mov [rsp + 32], eax
    mov dword [rsp + 40], C_LETTERBOX
    call fillBox
    mov rcx, [rsp + LB_HDC]
    mov edx, [rsp + LB_SAVED]
    call RestoreDC
.done:
    RETURN LB_FRAME

; RCX = HDC, RDX = RECT кадра. Настраивает масштаб GDI для рисования без буфера.
DP_FRAME equ 56
DP_HDC   equ 32
DP_VIEW  equ 40
DP_SAVED equ 48
PROC drawSceneDirect, DP_FRAME
    mov [rsp + DP_HDC], rcx
    mov [rsp + DP_VIEW], rdx
    call SaveDC
    test eax, eax
    jz .done
    mov [rsp + DP_SAVED], eax
    mov rcx, [rsp + DP_HDC]
    mov edx, MM_ANISOTROPIC
    call SetMapMode
    test eax, eax
    jz .restore
    mov rcx, [rsp + DP_HDC]
    mov edx, GUI_CLIENT_W
    mov r8d, GUI_CLIENT_H
    xor r9d, r9d
    call SetWindowExtEx
    test eax, eax
    jz .restore
    mov rax, [rsp + DP_VIEW]
    mov rcx, [rsp + DP_HDC]
    mov edx, [rax + 8]
    sub edx, [rax]
    mov r8d, [rax + 12]
    sub r8d, [rax + 4]
    xor r9d, r9d
    call SetViewportExtEx
    test eax, eax
    jz .restore
    mov rax, [rsp + DP_VIEW]
    mov rcx, [rsp + DP_HDC]
    mov edx, [rax]
    mov r8d, [rax + 4]
    xor r9d, r9d
    call SetViewportOrgEx
    test eax, eax
    jz .restore
    mov rcx, [rsp + DP_HDC]
    call drawScene
.restore:
    mov rcx, [rsp + DP_HDC]
    mov edx, [rsp + DP_SAVED]
    call RestoreDC
.done:
    RETURN DP_FRAME

; RCX = HDC, EDX/R8D = x/y, R9D = ширина.
; Пятый аргумент = высота, шестой = COLORREF.
BOX_FRAME equ 72
PROC fillBox, BOX_FRAME
    mov [rsp + 48], rcx
    mov [rsp + 56], edx
    mov [rsp + 60], r8d
    mov [rsp + 64], r9d
    mov edx, [rsp + BOX_FRAME + 48]
    call SetDCBrushColor
    mov rcx, [rsp + 48]
    mov edx, [rsp + 56]
    mov r8d, [rsp + 60]
    mov r9d, [rsp + 64]
    mov eax, [rsp + BOX_FRAME + 40]
    mov dword [rsp + 32], eax
    mov dword [rsp + 40], PATCOPY
    call PatBlt
    RETURN BOX_FRAME

; RCX = HDC, EDX/R8D = x/y, R9 = строка UTF-16.
; Пятый аргумент = длина строки, шестой = COLORREF.
TEXT_FRAME equ 72
PROC drawText, TEXT_FRAME
    mov [rsp + 40], rcx
    mov [rsp + 48], edx
    mov [rsp + 52], r8d
    mov [rsp + 56], r9
    mov edx, [rsp + TEXT_FRAME + 48]
    call SetTextColor
    mov rcx, [rsp + 40]
    mov edx, [rsp + 48]
    mov r8d, [rsp + 52]
    mov r9, [rsp + 56]
    mov eax, [rsp + TEXT_FRAME + 40]
    mov dword [rsp + 32], eax
    call TextOutW
    RETURN TEXT_FRAME

; RCX = HDC, EDX/R8D = x/y, R9D = беззнаковое число, пятый аргумент = цвет.
; Формирует цифры справа налево в локальном массиве WCHAR.
NUMBER_FRAME equ 72
PROC drawNumber, NUMBER_FRAME
    mov [rsp + 48], edx
    mov eax, r9d
    lea r9, [rsp + 72]
    mov r10d, 10
    xor r11d, r11d
.digit:
    xor edx, edx
    div r10d
    add edx, '0'
    sub r9, 2
    mov [r9], dx
    inc r11d
    test eax, eax
    jnz .digit
    mov edx, [rsp + 48]
    mov dword [rsp + 32], r11d
    mov eax, [rsp + NUMBER_FRAME + 40]
    mov dword [rsp + 40], eax
    call drawText
    RETURN NUMBER_FRAME

; RCX = HDC, EDX/R8D = x/y, R9D = размер клетки, пятый аргумент = 1 или 2.
TILE_FRAME equ 72
PROC drawTile, TILE_FRAME
    mov [rsp + 48], rcx
    mov [rsp + 56], edx
    mov [rsp + 60], r8d
    mov [rsp + 64], r9d
    mov eax, [rsp + TILE_FRAME + 40]
    lea r10, [tileColor]
    mov eax, [r10 + rax * 4]
    mov dword [rsp + 40], eax
    inc edx
    inc r8d
    sub r9d, 2
    mov dword [rsp + 32], r9d
    call fillBox

    mov rcx, [rsp + 48]
    mov edx, [rsp + 56]
    mov r8d, [rsp + 60]
    mov r9d, [rsp + 64]
    mov eax, [rsp + TILE_FRAME + 40]
    lea r10, [tileEdge]
    mov eax, [r10 + rax * 4]
    mov dword [rsp + 40], eax
    add edx, 2
    add r8d, 2
    sub r9d, 4
    mov dword [rsp + 32], 2
    call fillBox
    RETURN TILE_FRAME

; Следующие макросы заполняют аргументы простых примитивов GDI.
; Каждый вызывающий сохраняет используемый HDC по смещению FRAME_DC.
FRAME_DC equ 48
%macro BOX 5
    mov rcx, [rsp + FRAME_DC]
    mov edx, %1
    mov r8d, %2
    mov r9d, %3
    mov dword [rsp + 32], %4
    mov dword [rsp + 40], %5
    call fillBox
%endmacro

%macro LABEL 4
    mov rcx, [rsp + FRAME_DC]
    mov edx, %1
    mov r8d, %2
    lea r9, [%3]
    mov dword [rsp + 32], %3.len
    mov dword [rsp + 40], %4
    call drawText
%endmacro

; RCX = HDC. Поле, сетка и клетки из общего игрового состояния.
BOARD_FRAME equ 72
BOARD_INDEX equ 56
PROC drawBoard, BOARD_FRAME
    mov [rsp + FRAME_DC], rcx
    BOX GUI_BOARD_X - 2, GUI_BOARD_Y - 2, GUI_BOARD_W + 4, GUI_BOARD_H + 4, C_FRAME
    BOX GUI_BOARD_X, GUI_BOARD_Y, GUI_BOARD_W, GUI_BOARD_H, C_EMPTY

    mov dword [rsp + BOARD_INDEX], 1
.columns:
    imul eax, [rsp + BOARD_INDEX], GUI_CELL
    add eax, GUI_BOARD_X - 1
    BOX eax, GUI_BOARD_Y, 2, GUI_BOARD_H, C_GRID
    inc dword [rsp + BOARD_INDEX]
    cmp dword [rsp + BOARD_INDEX], BOARD_WIDTH
    jb .columns
    mov dword [rsp + BOARD_INDEX], 1
.rows:
    imul eax, [rsp + BOARD_INDEX], GUI_CELL
    add eax, GUI_BOARD_Y - 1
    BOX GUI_BOARD_X, eax, GUI_BOARD_W, 2, C_GRID
    inc dword [rsp + BOARD_INDEX]
    cmp dword [rsp + BOARD_INDEX], BOARD_HEIGHT
    jb .rows

    call composeDisplayBoard
    mov dword [rsp + BOARD_INDEX], 0
.cells:
    mov eax, [rsp + BOARD_INDEX]
    lea r10, [displayBoard]
    movzx ecx, byte [r10 + rax]
    test ecx, ecx
    jz .next
    mov dword [rsp + 32], ecx
    xor edx, edx
    mov r10d, BOARD_WIDTH
    div r10d                  ; EAX = строка, EDX = столбец
    imul edx, GUI_CELL
    add edx, GUI_BOARD_X
    imul r8d, eax, GUI_CELL
    add r8d, GUI_BOARD_Y
    mov r9d, GUI_CELL
    mov rcx, [rsp + FRAME_DC]
    call drawTile
.next:
    inc dword [rsp + BOARD_INDEX]
    cmp dword [rsp + BOARD_INDEX], BOARD_WIDTH * BOARD_HEIGHT
    jb .cells
    RETURN BOARD_FRAME

; RCX = HDC. Рисует вспышку на границах очищенных рядов.
; Возраст в миллисекундах выбирает оттенок от яркой меди к тёмной сетке.
FLASH_FRAME equ 72
FLASH_ROW   equ 56
FLASH_COLOR equ 60
FLASH_TOP   equ 64
PROC drawRowFlash, FLASH_FRAME
    mov eax, [rowFlashAge]
    cmp eax, ROW_FLASH_MS
    jae .done
    mov [rsp + FRAME_DC], rcx
    imul eax, ROW_FLASH_SHADES
    xor edx, edx
    mov r10d, ROW_FLASH_MS
    div r10d
    lea r10, [rowFlashColors]
    mov eax, [r10 + rax * 4]
    mov [rsp + FLASH_COLOR], eax
    mov dword [rsp + FLASH_ROW], 0
.row:
    mov eax, [rsp + FLASH_ROW]
    lea r10, [rowFlashRows]
    cmp byte [r10 + rax], 0
    je .next
    imul eax, GUI_CELL
    add eax, GUI_BOARD_Y - 1
    mov [rsp + FLASH_TOP], eax
    mov eax, [rsp + FLASH_COLOR]
    BOX GUI_BOARD_X, [rsp + FLASH_TOP], GUI_BOARD_W, 2, eax
    mov r11d, [rsp + FLASH_TOP]
    add r11d, GUI_CELL
    mov eax, [rsp + FLASH_COLOR]
    BOX GUI_BOARD_X, r11d, GUI_BOARD_W, 2, eax
.next:
    inc dword [rsp + FLASH_ROW]
    cmp dword [rsp + FLASH_ROW], BOARD_HEIGHT
    jb .row
.done:
    RETURN FLASH_FRAME

; RCX = HDC. Вычисляет ширину и высоту следующей фигуры для центрирования.
PREVIEW_FRAME equ 72
PREVIEW_SHAPE equ 56
PREVIEW_LEFT  equ 64
PREVIEW_TOP   equ 68
PROC drawPreview, PREVIEW_FRAME
    mov [rsp + FRAME_DC], rcx
    mov eax, [nextShape]
    shl eax, ORIENTATION_SHIFT + 2
    lea r10, [shapeTable]
    add r10, rax
    mov [rsp + PREVIEW_SHAPE], r10
    xor eax, eax
    xor edx, edx
.bounds:
    movzx ecx, byte [r10]
    cmp ecx, 255
    je .center
    cmp eax, ecx
    cmovb eax, ecx
    movzx ecx, byte [r10 + 1]
    cmp edx, ecx
    cmovb edx, ecx
    add r10, 2
    jmp .bounds
.center:
    inc eax
    inc edx
    imul eax, PREVIEW_CELL
    imul edx, PREVIEW_CELL
    mov ecx, GUI_SIDE_W
    sub ecx, eax
    sar ecx, 1
    add ecx, GUI_SIDE_X
    mov [rsp + PREVIEW_LEFT], ecx
    mov ecx, PREVIEW_H
    sub ecx, edx
    sar ecx, 1
    add ecx, PREVIEW_Y
    mov [rsp + PREVIEW_TOP], ecx
.tile:
    mov r10, [rsp + PREVIEW_SHAPE]
    movzx edx, byte [r10]
    cmp edx, 255
    je .done
    imul edx, PREVIEW_CELL
    add edx, [rsp + PREVIEW_LEFT]
    movzx r8d, byte [r10 + 1]
    imul r8d, PREVIEW_CELL
    add r8d, [rsp + PREVIEW_TOP]
    mov rcx, [rsp + FRAME_DC]
    mov r9d, PREVIEW_CELL
    mov dword [rsp + 32], 2
    call drawTile
    add qword [rsp + PREVIEW_SHAPE], 2
    jmp .tile
.done:
    RETURN PREVIEW_FRAME

; RCX = HDC. Рисует кнопки в координатах, общих с обработкой мыши.
BUTTON_FRAME equ 72
PROC drawButtons, BUTTON_FRAME
    mov [rsp + FRAME_DC], rcx
    mov eax, C_BUTTON
    cmp byte [paused], 0
    je .disabled
    mov eax, C_BUTTON_PAUSE
.disabled:
    cmp byte [gameOver], 0
    je .pauseBox
    mov eax, C_BUTTON_OFF
.pauseBox:
    BOX GUI_SIDE_X, GUI_PAUSE_Y, GUI_SIDE_W, GUI_BUTTON_H, eax
    BOX GUI_SIDE_X, GUI_RESTART_Y, GUI_SIDE_W, GUI_BUTTON_H, C_BUTTON
    BOX GUI_SIDE_X + GUI_SIDE_W - 38, GUI_PAUSE_Y + 9, 22, 20, C_CARD_INSET
    BOX GUI_SIDE_X + GUI_SIDE_W - 38, GUI_RESTART_Y + 9, 22, 20, C_CARD_INSET

    cmp byte [paused], 0
    jne .resume
    LABEL GUI_SIDE_X + 16, GUI_PAUSE_Y + 9, pauseText, C_TEXT
    jmp .labels
.resume:
    LABEL GUI_SIDE_X + 16, GUI_PAUSE_Y + 9, resumeText, C_TEXT
.labels:
    LABEL GUI_SIDE_X + 16, GUI_RESTART_Y + 9, restartText, C_TEXT
    LABEL GUI_SIDE_X + GUI_SIDE_W - 31, GUI_PAUSE_Y + 9, pauseKey, C_MUTED
    LABEL GUI_SIDE_X + GUI_SIDE_W - 31, GUI_RESTART_Y + 9, restartKey, C_MUTED
    RETURN BUTTON_FRAME

; RCX = HDC, RDX = шрифт заголовка, R8 = шрифт обычных надписей.
; Вызывается для паузы или окончания партии.
OVERLAY_FRAME equ 80 + 8
PROC drawOverlay, OVERLAY_FRAME
    mov [rsp + FRAME_DC], rcx
    mov [rsp + 56], rdx
    mov [rsp + 64], r8
    BOX OVERLAY_X, OVERLAY_Y, OVERLAY_W, 124, C_FRAME
    BOX OVERLAY_X + 2, OVERLAY_Y + 2, OVERLAY_W - 4, 120, C_BACKGROUND
    BOX OVERLAY_X + 2, OVERLAY_Y + 2, OVERLAY_W - 4, 3, C_ACTIVE
    mov rcx, [rsp + FRAME_DC]
    mov edx, TA_CENTER
    call SetTextAlign

    mov rcx, [rsp + FRAME_DC]
    mov rdx, [rsp + 56]
    call SelectObject
    cmp byte [gameOver], 0
    jne .gameOver
    LABEL GUI_BOARD_X + GUI_BOARD_W / 2, OVERLAY_Y + 20, pauseText, C_TEXT
    jmp .hint
.gameOver:
    LABEL GUI_BOARD_X + GUI_BOARD_W / 2, OVERLAY_Y + 20, gameOverText, C_TEXT
.hint:
    mov rcx, [rsp + FRAME_DC]
    mov rdx, [rsp + 64]
    call SelectObject
    cmp byte [gameOver], 0
    jne .restart
    LABEL GUI_BOARD_X + GUI_BOARD_W / 2, OVERLAY_Y + 77, resumeHelp, C_MUTED
    jmp .done
.restart:
    LABEL GUI_BOARD_X + GUI_BOARD_W / 2, OVERLAY_Y + 77, restartHelp, C_MUTED
.done:
    RETURN OVERLAY_FRAME

; RCX = HDC. Рисует весь кадр. Перед удалением шрифтов восстанавливает DC.
SCENE_FRAME  equ 88
SCENE_BODY   equ 56
SCENE_LARGE  equ 64
SCENE_SAVED  equ 72
PROC drawScene, SCENE_FRAME
    mov [rsp + FRAME_DC], rcx
    call SaveDC
    test eax, eax
    jz .done
    mov [rsp + SCENE_SAVED], eax
    mov ecx, DC_BRUSH
    call GetStockObject
    mov rcx, [rsp + FRAME_DC]
    mov rdx, rax
    call SelectObject
    mov rcx, [rsp + FRAME_DC]
    mov edx, TRANSPARENT
    call SetBkMode
    lea rcx, [bodyFont]
    call CreateFontIndirectW
    mov [rsp + SCENE_BODY], rax
    lea rcx, [displayFont]
    call CreateFontIndirectW
    mov [rsp + SCENE_LARGE], rax

    BOX 0, 0, GUI_CLIENT_W, GUI_CLIENT_H, C_BACKGROUND
    BOX GUI_BOARD_X, GUI_BOARD_Y - 17, GUI_CLIENT_W - 2 * GUI_BOARD_X, 2, C_FRAME
    BOX GUI_BOARD_X, GUI_BOARD_Y - 17, 74, 2, C_ACTIVE
    mov rcx, [rsp + FRAME_DC]
    call drawBoard
    mov rcx, [rsp + FRAME_DC]
    call drawRowFlash
    BOX GUI_SIDE_X, GUI_BOARD_Y, GUI_SIDE_W, 96, C_CARD
    BOX GUI_SIDE_X, 196, GUI_SIDE_W, 122, C_CARD
    BOX GUI_SIDE_X + 12, PREVIEW_Y, GUI_SIDE_W - 24, PREVIEW_H, C_CARD_INSET
    BOX GUI_SIDE_X, 330, GUI_SIDE_W, 66, C_CARD
    mov rcx, [rsp + FRAME_DC]
    call drawPreview

    mov rcx, [rsp + FRAME_DC]
    mov rdx, [rsp + SCENE_LARGE]
    call SelectObject
    LABEL GUI_BOARD_X, 14, titleText, C_TEXT
    mov rcx, [rsp + FRAME_DC]
    mov edx, GUI_SIDE_X + 16
    mov r8d, GUI_BOARD_Y + 32
    mov r9d, [score]
    mov dword [rsp + 32], C_TEXT
    call drawNumber
    mov rcx, [rsp + FRAME_DC]
    mov edx, TA_RIGHT
    call SetTextAlign
    mov rcx, [rsp + FRAME_DC]
    mov edx, GUI_SIDE_X + GUI_SIDE_W - 16
    mov r8d, 337
    mov r9d, [charges]
    mov dword [rsp + 32], C_ACTIVE_LIGHT
    call drawNumber
    mov rcx, [rsp + FRAME_DC]
    xor edx, edx
    call SetTextAlign
    mov rcx, [rsp + FRAME_DC]
    mov rdx, [rsp + SCENE_BODY]
    call SelectObject
    LABEL GUI_SIDE_X + 16, GUI_BOARD_Y + 10, scoreText, C_MUTED
    LABEL GUI_SIDE_X + 16, 204, nextText, C_MUTED
    LABEL GUI_SIDE_X + 16, 351, chargesText, C_MUTED
    mov rcx, [rsp + FRAME_DC]
    call drawButtons
    LABEL GUI_SIDE_X, 517, helpMoves, C_MUTED
    LABEL GUI_SIDE_X, 542, helpDrop, C_MUTED
    LABEL GUI_SIDE_X, 567, helpOther, C_MUTED

    mov al, [paused]
    or al, [gameOver]
    jz .release
    mov rcx, [rsp + FRAME_DC]
    mov rdx, [rsp + SCENE_LARGE]
    mov r8, [rsp + SCENE_BODY]
    call drawOverlay
.release:
    mov rcx, [rsp + FRAME_DC]
    mov edx, [rsp + SCENE_SAVED]
    call RestoreDC
    mov rcx, [rsp + SCENE_LARGE]
    test rcx, rcx
    jz .releaseBody
    call DeleteObject
.releaseBody:
    mov rcx, [rsp + SCENE_BODY]
    test rcx, rcx
    jz .done
    call DeleteObject
.done:
    RETURN SCENE_FRAME
