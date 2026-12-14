bits 64
default rel

%include "layout.inc"

global paintWindow, releasePaintResources
extern composeDisplayBoard, displayBoard, shapeTable, nextShape, previewTail
extern score, highScore, level, totalRows, charges, rowsTowardCharge
extern paused, gameOver, remeltStatus, soundEnabled
extern rowFlashRows, rowFlashAge, effectKind, effectAge, effectCells
extern fitGuiViewport, hoveredButton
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
C_GHOST        equ RGB(157,116,83)
C_HOT          equ RGB(255,227,170)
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
PREVIEW_Y     equ 231
PREVIEW_H     equ 62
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
statFont:
    FONT 21, 650

tileColor dd C_EMPTY, C_FIXED, C_ACTIVE, C_GHOST
tileEdge  dd C_GRID, C_FIXED_LIGHT, C_ACTIVE_LIGHT
rowFlashColors:
    dd C_HOT, C_ACTIVE_LIGHT, RGB(233,161,101), RGB(220,146,91)
    dd RGB(205,132,80), RGB(189,119,76), RGB(173,108,72), RGB(155,99,68)
    dd RGB(138,89,64), RGB(120,80,60), RGB(104,72,58), RGB(88,64,55)
    dd RGB(72,55,52), RGB(57,48,49), RGB(43,42,46), RGB(32,36,42)
ROW_FLASH_SHADES equ ($ - rowFlashColors) / 4

TEXT titleText, "Переплавка"
TEXT levelText, "Уровень"
TEXT rowsText, "Ряды"
TEXT scoreText, "Счёт"
TEXT recordText, "Рекорд"
TEXT nextText, "Следующие фигуры"
TEXT chargesText, "Заряды"
TEXT progressText, "Рядов до заряда"
TEXT remeltDone, "Готово! Теперь домино"
TEXT remeltEmpty, "Нет заряда"
TEXT remeltDomino, "Уже домино"
TEXT remeltBlocked, "Нет места для домино"
TEXT pauseText, "Пауза"
TEXT resumeText, "Продолжить"
TEXT restartText, "Новая игра"
TEXT pauseKey, "P"
TEXT restartKey, "R"
TEXT helpMoves, "← →  Сдвиг"
TEXT helpTurn, "↑  Поворот"
TEXT helpDown, "↓  Вниз"
TEXT helpDrop, "Пробел  Сброс"
TEXT helpRemelt, "C  В домино"
TEXT helpExit, "Esc  Выход"
TEXT soundOn, "M  Звук включён"
TEXT soundOff, "M  Звук выключен"
TEXT gameOverText, "Партия окончена"
TEXT resumeHelp, "Продолжить игру · P"
TEXT restartHelp, "Начать заново · R"

; Окно одно. Размер логической сцены постоянен даже при растягивании окна.
section .bss align=8
sceneDC       resq 1
sceneBitmap   resq 1
fontBody      resq 1
fontDisplay   resq 1
fontStat      resq 1

section .text
; RCX = контекст окна. EAX = 1, если буфер готов к рисованию.
PROC prepareBuffer, 40
    cmp qword [sceneDC], 0
    jne .ready
    mov [rsp + 32], rcx
    call CreateCompatibleDC
    test rax, rax
    jz .failed
    mov [sceneDC], rax
    mov rcx, [rsp + 32]
    mov edx, GUI_CLIENT_W
    mov r8d, GUI_CLIENT_H
    call CreateCompatibleBitmap
    mov [sceneBitmap], rax
    test rax, rax
    jz .failed
    mov rcx, [sceneDC]
    mov rdx, rax
    call SelectObject
    test rax, rax
    jz .failed
.ready:
    mov eax, 1
    jmp .done
.failed:
    call releasePaintResources
    xor eax, eax
.done:
    RETURN 40

; При нехватке ресурсов повторяем попытку создать шрифт в следующем кадре.
%macro ENSURE_FONT 2
    cmp qword [%1], 0
    jne %%ready
    lea rcx, [%2]
    call CreateFontIndirectW
    mov [%1], rax
%%ready:
%endmacro

%macro FREE_OBJECT 1
    mov rcx, [%1]
    test rcx, rcx
    jz %%done
    call DeleteObject
    mov qword [%1], 0
%%done:
%endmacro

; Без аргументов и результата. Сначала освобождаем DC, чтобы он перестал
; удерживать выбранный bitmap. Повторный вызов безопасен.
PROC releasePaintResources, 40
    mov rcx, [sceneDC]
    test rcx, rcx
    jz .objects
    call DeleteDC
    mov qword [sceneDC], 0
.objects:
    FREE_OBJECT sceneBitmap
    FREE_OBJECT fontBody
    FREE_OBJECT fontDisplay
    FREE_OBJECT fontStat
    RETURN 40

; RCX = HWND. Рисует логический кадр в памяти и переносит его в центральную
; область окна, сохраняя пропорции. При сбое буфера использует контекст окна.
PW_FRAME    equ 216  ; 88 байт для StretchBlt, затем локальные переменные
PW_HWND     equ 88
PW_HDC      equ 96
PW_PAINT    equ 104  ; PAINTSTRUCT занимает 72 байта на x64
PW_CLIENT   equ 176  ; RECT клиентской области в пикселях
PW_VIEW     equ 192  ; RECT логического кадра в клиентской области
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

    mov rcx, [rsp + PW_HDC]
    call prepareBuffer
    test eax, eax
    jz .direct
    mov rcx, [sceneDC]
    call drawScene
    test eax, eax
    jz .discard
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
    mov rax, [sceneDC]
    mov [rsp + 40], rax
    mov dword [rsp + 48], 0
    mov dword [rsp + 56], 0
    mov dword [rsp + 64], GUI_CLIENT_W
    mov dword [rsp + 72], GUI_CLIENT_H
    mov dword [rsp + 80], SRCCOPY
    call StretchBlt
    test eax, eax
    jnz .endPaint
.discard:
    call releasePaintResources
.direct:
    mov rcx, [rsp + PW_HDC]
    lea rdx, [rsp + PW_VIEW]
    call drawSceneDirect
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

; RCX = HDC, EDX/R8D = x/y, R9D = размер, пятый аргумент = тип из displayBoard.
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
    cmp eax, 3
    je .ghost
    lea r10, [tileEdge]
    mov eax, [r10 + rax * 4]
    mov dword [rsp + 40], eax
    add edx, 2
    add r8d, 2
    sub r9d, 4
    mov dword [rsp + 32], 2
    call fillBox
    jmp .done
.ghost:
    ; Оставляем контур толщиной два пикселя, середину заливаем фоном.
    add edx, 3
    add r8d, 3
    sub r9d, 6
    mov dword [rsp + 32], r9d
    mov dword [rsp + 40], C_EMPTY
    call fillBox
.done:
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

%macro NUMBER 4
    mov rcx, [rsp + FRAME_DC]
    mov edx, %1
    mov r8d, %2
    mov r9d, %3
    mov dword [rsp + 32], %4
    call drawNumber
%endmacro

%macro SELECT_FONT 1
    mov rcx, [rsp + FRAME_DC]
    mov rdx, [%1]
    call SelectObject
%endmacro

%macro TEXT_ALIGN 1
    mov rcx, [rsp + FRAME_DC]
    mov edx, %1
    call SetTextAlign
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

; RCX = HDC. Полоса на месте прежнего ряда сжимается к центру и темнеет.
; Новое содержимое поля видно сразу по обе стороны от полосы.
FLASH_FRAME equ 88
FLASH_ROW   equ 56
FLASH_COLOR equ 60
FLASH_TOP   equ 64
FLASH_HEIGHT equ 68
FLASH_LEFT equ 72
PROC drawRowFlash, FLASH_FRAME
    mov eax, [rowFlashAge]
    cmp eax, ROW_FLASH_MS
    jae .done
    mov [rsp + FRAME_DC], rcx
    mov ecx, ROW_FLASH_MS
    sub ecx, eax
    imul eax, ecx, GUI_CELL - 2
    xor edx, edx
    mov r10d, ROW_FLASH_MS
    div r10d
    mov [rsp + FLASH_HEIGHT], eax
    mov eax, [rowFlashAge]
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
    add eax, GUI_BOARD_Y + GUI_CELL / 2
    mov ecx, [rsp + FLASH_HEIGHT]
    shr ecx, 1
    sub eax, ecx
    mov [rsp + FLASH_TOP], eax
    mov dword [rsp + FLASH_LEFT], GUI_BOARD_X + 1
.tile:
    mov r10d, [rsp + FLASH_HEIGHT]
    test r10d, r10d
    jz .done
    mov eax, [rsp + FLASH_COLOR]
    BOX [rsp + FLASH_LEFT], [rsp + FLASH_TOP], GUI_CELL - 2, r10d, eax
    add dword [rsp + FLASH_LEFT], GUI_CELL
    cmp dword [rsp + FLASH_LEFT], GUI_BOARD_X + GUI_BOARD_W
    jb .tile
.next:
    inc dword [rsp + FLASH_ROW]
    cmp dword [rsp + FLASH_ROW], BOARD_HEIGHT
    jb .row
.done:
    RETURN FLASH_FRAME

; RCX = HDC. Используем снимок клеток в момент события, поэтому эффект
; остаётся на своём месте, даже если игрок уже двигает следующую фигуру.
FX_FRAME equ 88
FX_INDEX equ 56
FX_LEFT  equ 60
FX_TOP   equ 64
FX_STEP  equ 68
FX_COLOR equ 72
PROC drawPieceEffect, FX_FRAME
    cmp byte [effectKind], 0
    je .done
    mov eax, [effectAge]
    cmp eax, EFFECT_MS
    jae .done
    mov [rsp + FRAME_DC], rcx
    imul eax, ROW_FLASH_SHADES
    xor edx, edx
    mov ecx, EFFECT_MS
    div ecx
    mov [rsp + FX_STEP], eax
    lea r10, [rowFlashColors]
    mov eax, [r10 + rax * 4]
    mov [rsp + FX_COLOR], eax
    mov dword [rsp + FX_INDEX], 0
.each:
    mov eax, [rsp + FX_INDEX]
    lea r10, [effectCells]
    cmp byte [r10 + rax], 0
    je .next
    xor edx, edx
    mov ecx, BOARD_WIDTH
    div ecx
    imul edx, GUI_CELL
    add edx, GUI_BOARD_X
    mov [rsp + FX_LEFT], edx
    imul eax, GUI_CELL
    add eax, GUI_BOARD_Y
    mov [rsp + FX_TOP], eax
    cmp byte [effectKind], 2
    je .sparks
    ; При приземлении светлая черта сужается у нижнего ребра клетки.
    mov eax, [rsp + FX_STEP]
    mov r11d, GUI_CELL - 4
    sub r11d, eax
    shr eax, 1
    add eax, [rsp + FX_LEFT]
    add eax, 2
    mov [rsp + FX_LEFT], eax
    mov r10d, [rsp + FX_TOP]
    add r10d, GUI_CELL - 4
    mov eax, [rsp + FX_COLOR]
    BOX [rsp + FX_LEFT], r10d, r11d, 3, eax
    jmp .next
.sparks:
    ; Две искры расходятся от середины верхнего края по разным траекториям.
    mov eax, [rsp + FX_LEFT]
    add eax, GUI_CELL / 2 - 5
    sub eax, [rsp + FX_STEP]
    mov r10d, [rsp + FX_TOP]
    add r10d, 9
    sub r10d, [rsp + FX_STEP]
    mov r11d, [rsp + FX_COLOR]
    BOX eax, r10d, 3, 3, r11d
    mov eax, [rsp + FX_LEFT]
    add eax, GUI_CELL / 2 + 2
    add eax, [rsp + FX_STEP]
    mov r10d, [rsp + FX_TOP]
    add r10d, 17
    sub r10d, [rsp + FX_STEP]
    sub r10d, [rsp + FX_STEP]
    mov r11d, [rsp + FX_COLOR]
    BOX eax, r10d, 2, 4, r11d
.next:
    inc dword [rsp + FX_INDEX]
    cmp dword [rsp + FX_INDEX], BOARD_SIZE
    jb .each
.done:
    RETURN FX_FRAME

; RCX = HDC, EDX = тип, R8D = центр по X, R9D = размер клетки.
; Габариты берём из таблицы стартовой ориентации.
PREVIEW_FRAME equ 88
PREVIEW_SHAPE equ 56
PREVIEW_LEFT  equ 64
PREVIEW_TOP   equ 68
PREVIEW_SIZE  equ 72
PROC drawPreview, PREVIEW_FRAME
    mov [rsp + FRAME_DC], rcx
    mov [rsp + PREVIEW_LEFT], r8d
    mov [rsp + PREVIEW_SIZE], r9d
    mov eax, edx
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
    imul eax, [rsp + PREVIEW_SIZE]
    imul edx, [rsp + PREVIEW_SIZE]
    shr eax, 1
    sub [rsp + PREVIEW_LEFT], eax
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
    imul edx, [rsp + PREVIEW_SIZE]
    add edx, [rsp + PREVIEW_LEFT]
    movzx r8d, byte [r10 + 1]
    imul r8d, [rsp + PREVIEW_SIZE]
    add r8d, [rsp + PREVIEW_TOP]
    mov rcx, [rsp + FRAME_DC]
    mov r9d, [rsp + PREVIEW_SIZE]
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
    cmp byte [hoveredButton], BUTTON_RESTART
    je .hoverRestart
    cmp byte [hoveredButton], BUTTON_PAUSE
    jne .pauseLabel
    cmp byte [gameOver], 0
    jne .pauseLabel
    BOX GUI_SIDE_X, GUI_PAUSE_Y, 3, GUI_BUTTON_H, C_ACTIVE_LIGHT
    jmp .pauseLabel
.hoverRestart:
    BOX GUI_SIDE_X, GUI_RESTART_Y, 3, GUI_BUTTON_H, C_ACTIVE_LIGHT

.pauseLabel:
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

; RCX = HDC. Статистика партии и три фигуры в порядке появления.
PANEL_FRAME equ 56
SIDE_LEFT   equ GUI_SIDE_X + 14
SIDE_RIGHT  equ GUI_SIDE_X + GUI_SIDE_W - 14
PROC drawStats, PANEL_FRAME
    mov [rsp + FRAME_DC], rcx
    SELECT_FONT fontBody
    LABEL SIDE_LEFT, 11, levelText, C_MUTED
    LABEL GUI_SIDE_X + 113, 11, rowsText, C_MUTED
    SELECT_FONT fontStat
    NUMBER SIDE_LEFT, 30, [level], C_ACTIVE_LIGHT
    NUMBER GUI_SIDE_X + 113, 30, [totalRows], C_TEXT

    BOX GUI_SIDE_X, GUI_BOARD_Y, GUI_SIDE_W, 98, C_CARD
    SELECT_FONT fontBody
    LABEL SIDE_LEFT, 96, scoreText, C_MUTED
    LABEL SIDE_LEFT, 156, recordText, C_MUTED
    TEXT_ALIGN TA_RIGHT
    NUMBER SIDE_RIGHT, 156, [highScore], C_TEXT
    TEXT_ALIGN 0
    SELECT_FONT fontDisplay
    cmp dword [score], 1000000000
    jb .score
    SELECT_FONT fontStat              ; в карточку помещаются все десять цифр
.score:
    NUMBER SIDE_LEFT, 110, [score], C_TEXT

    BOX GUI_SIDE_X, 198, GUI_SIDE_W, 106, C_CARD
    SELECT_FONT fontBody
    LABEL SIDE_LEFT, 205, nextText, C_MUTED
    BOX GUI_SIDE_X + 10, PREVIEW_Y, 76, PREVIEW_H, C_CARD_INSET
    BOX GUI_SIDE_X + 92, PREVIEW_Y, 57, PREVIEW_H, C_CARD_INSET
    BOX GUI_SIDE_X + 155, PREVIEW_Y, 57, PREVIEW_H, C_CARD_INSET
    mov rcx, [rsp + FRAME_DC]
    mov edx, [nextShape]
    mov r8d, GUI_SIDE_X + 48
    mov r9d, 18
    call drawPreview
    mov rcx, [rsp + FRAME_DC]
    mov edx, [previewTail]
    mov r8d, GUI_SIDE_X + 120
    mov r9d, 13
    call drawPreview
    mov rcx, [rsp + FRAME_DC]
    mov edx, [previewTail + 4]
    mov r8d, GUI_SIDE_X + 183
    mov r9d, 13
    call drawPreview
    RETURN PANEL_FRAME

; RCX = HDC. Каждый сегмент — один ряд. После C текст на время меняется.
CHARGE_FRAME equ 72
SEGMENT_INDEX equ 56
SEGMENT_STEP equ (GUI_SIDE_W - 2 * 14 + 4) / ROWS_PER_CHARGE
PROC drawCharges, CHARGE_FRAME
    mov [rsp + FRAME_DC], rcx
    BOX GUI_SIDE_X, 316, GUI_SIDE_W, 83, C_CARD
    SELECT_FONT fontBody
    LABEL SIDE_LEFT, 326, chargesText, C_TEXT
    SELECT_FONT fontStat
    TEXT_ALIGN TA_RIGHT
    NUMBER SIDE_RIGHT, 322, [charges], C_ACTIVE_LIGHT
    TEXT_ALIGN 0
    SELECT_FONT fontBody
    mov dword [rsp + SEGMENT_INDEX], 0
.segment:
    mov eax, [rsp + SEGMENT_INDEX]
    mov r10d, C_FRAME
    cmp eax, [rowsTowardCharge]
    jae .paint
    mov r10d, C_ACTIVE_LIGHT
.paint:
    imul eax, SEGMENT_STEP
    add eax, SIDE_LEFT
    BOX eax, 354, SEGMENT_STEP - 4, 5, r10d
    inc dword [rsp + SEGMENT_INDEX]
    cmp dword [rsp + SEGMENT_INDEX], ROWS_PER_CHARGE
    jb .segment

    mov al, [remeltStatus]
    cmp al, 1
    je .success
    cmp al, 2
    je .empty
    cmp al, 3
    je .domino
    cmp al, 4
    je .blocked
    LABEL SIDE_LEFT, 368, progressText, C_MUTED
    TEXT_ALIGN TA_RIGHT
    mov eax, ROWS_PER_CHARGE
    sub eax, [rowsTowardCharge]
    NUMBER SIDE_RIGHT, 368, eax, C_TEXT
    TEXT_ALIGN 0
    jmp .done
.success:
    LABEL SIDE_LEFT, 368, remeltDone, C_ACTIVE_LIGHT
    jmp .done
.empty:
    LABEL SIDE_LEFT, 368, remeltEmpty, C_ACTIVE_LIGHT
    jmp .done
.domino:
    LABEL SIDE_LEFT, 368, remeltDomino, C_ACTIVE_LIGHT
    jmp .done
.blocked:
    LABEL SIDE_LEFT, 368, remeltBlocked, C_ACTIVE_LIGHT
.done:
    RETURN CHARGE_FRAME

; RCX = HDC. EAX = 1 после успешной отрисовки и восстановления DC.
; Если SaveDC отказал, paintWindow не копирует незаполненный буфер.
SCENE_FRAME equ 72
SCENE_SAVED equ 56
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
    test rax, rax
    jz .failed
    mov rcx, [rsp + FRAME_DC]
    mov edx, TRANSPARENT
    call SetBkMode
    ENSURE_FONT fontBody, bodyFont
    ENSURE_FONT fontDisplay, displayFont
    ENSURE_FONT fontStat, statFont

    BOX 0, 0, GUI_CLIENT_W, GUI_CLIENT_H, C_BACKGROUND
    BOX GUI_BOARD_X, GUI_BOARD_Y - 17, GUI_CLIENT_W - 2 * GUI_BOARD_X, 2, C_FRAME
    BOX GUI_BOARD_X, GUI_BOARD_Y - 17, 74, 2, C_ACTIVE
    SELECT_FONT fontDisplay
    LABEL GUI_BOARD_X, 14, titleText, C_TEXT
    mov rcx, [rsp + FRAME_DC]
    call drawBoard
    mov rcx, [rsp + FRAME_DC]
    call drawPieceEffect
    mov rcx, [rsp + FRAME_DC]
    call drawRowFlash
    mov rcx, [rsp + FRAME_DC]
    call drawStats
    mov rcx, [rsp + FRAME_DC]
    call drawCharges
    mov rcx, [rsp + FRAME_DC]
    call drawButtons
    LABEL GUI_SIDE_X, 508, helpMoves, C_MUTED
    LABEL GUI_SIDE_X + 110, 508, helpTurn, C_MUTED
    LABEL GUI_SIDE_X, 530, helpDown, C_MUTED
    LABEL GUI_SIDE_X + 110, 530, helpDrop, C_MUTED
    LABEL GUI_SIDE_X, 552, helpRemelt, C_MUTED
    LABEL GUI_SIDE_X + 110, 552, helpExit, C_MUTED
    cmp byte [soundEnabled], 0
    je .muted
    LABEL GUI_SIDE_X, 574, soundOn, C_MUTED
    jmp .overlay
.muted:
    LABEL GUI_SIDE_X, 574, soundOff, C_MUTED
.overlay:
    mov al, [paused]
    or al, [gameOver]
    jz .restore
    mov rcx, [rsp + FRAME_DC]
    mov rdx, [fontDisplay]
    mov r8, [fontBody]
    call drawOverlay
.restore:
    mov rcx, [rsp + FRAME_DC]
    mov edx, [rsp + SCENE_SAVED]
    call RestoreDC
    jmp .done
.failed:
    mov rcx, [rsp + FRAME_DC]
    mov edx, [rsp + SCENE_SAVED]
    call RestoreDC
    xor eax, eax
.done:
    RETURN SCENE_FRAME
