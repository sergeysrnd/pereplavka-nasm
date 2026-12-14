bits 64
default rel
%include "layout.inc"

global guiStart
global rowFlashRows, rowFlashAge
global fitGuiViewport, hoveredButton
extern GetModuleHandleW, GetTickCount64, ExitProcess
extern LoadCursorW, RegisterClassExW, AdjustWindowRectEx, CreateWindowExW
extern ShowWindow, GetMessageW, TranslateMessage, DispatchMessageW
extern DefWindowProcW, InvalidateRect, SetTimer, KillTimer
extern DestroyWindow, PostQuitMessage, MessageBoxW
extern SetProcessDPIAware, SystemParametersInfoW, GetDC, ReleaseDC, GetDeviceCaps
extern GetClientRect, SetCapture, ReleaseCapture, TrackMouseEvent

extern resetGame, advanceGravity, handleKeyRepeat, clearKeys, togglePause
extern dirty, quitRequested, paintWindow, releasePaintResources
extern initGameServices, updateGameServices, closeGameServices, gameOver
extern clearedRows, rowClearEvent, paused, copyBytes

WM_DESTROY      equ 0x0002
WM_SIZE         equ 0x0005
WM_KILLFOCUS    equ 0x0008
WM_PAINT        equ 0x000F
WM_ERASEBKGND   equ 0x0014
WM_CANCELMODE   equ 0x001F
WM_KEYDOWN      equ 0x0100
WM_KEYUP        equ 0x0101
WM_SYSKEYUP     equ 0x0105
WM_TIMER        equ 0x0113
WM_MOUSEMOVE    equ 0x0200
WM_MOUSELEAVE   equ 0x02A3
WM_LBUTTONDOWN  equ 0x0201
WM_LBUTTONUP    equ 0x0202
WM_CAPTURECHANGED equ 0x0215
WINDOW_STYLE    equ 0x00CF0000 ; WS_OVERLAPPEDWINDOW
SIZE_MINIMIZED  equ 1
SPI_GETWORKAREA equ 0x0030
LOGPIXELSY      equ 90
DESIGN_DPI      equ 96
IDC_ARROW       equ 32512
SW_SHOWNORMAL   equ 1
MB_ICONERROR    equ 0x10
TIMER_ID        equ 1
TIMER_MS        equ 16         ; период проверки общего срока падения
START_FRAME     equ 104        ; shadow space и аргументы 5–12 CreateWindowExW
GUI_CALL_FRAME  equ 40
GUI_LOCAL_FRAME equ 56
INITIAL_FRAME   equ 72
SAVED_HWND      equ 32
SAVED_BUTTON    equ 40

RECT_LEFT   equ 0
RECT_TOP    equ 4
RECT_RIGHT  equ 8
RECT_BOTTOM equ 12
RECT_SIZE   equ 16

; Порядок и размеры полей WNDCLASSEXW на Windows x64.
struc WNDCLASSEXW
    .cbSize     resd 1
    .style      resd 1
    .wndProc    resq 1
    .classExtra resd 1
    .wndExtra   resd 1
    .instance   resq 1
    .icon       resq 1
    .cursor     resq 1
    .background resq 1
    .menuName   resq 1
    .className  resq 1
    .smallIcon  resq 1
endstruc

section .rdata
className dw __?utf16?__("PereplavkaGameWindow"), 0
windowTitle dw __?utf16?__("Переплавка"), 0
setupError dw __?utf16?__("Не удалось открыть игровое окно."), 0

section .data align=4
rowFlashAge dd ROW_FLASH_MS    ; прошедшие миллисекунды, предел означает конец
align 8
mouseTracking:
    dd 24, 2                    ; sizeof(TRACKMOUSEEVENT), TME_LEAVE
    dq 0, 0                     ; HWND и неиспользуемое время наведения

section .bss align=8
windowClass resb WNDCLASSEXW_size
message resb 48                ; MSG на Windows x64
windowHandle resq 1
rowFlashLastTick resq 1
windowRect resb RECT_SIZE
frameRect resb RECT_SIZE
workArea resb RECT_SIZE
pressedButton resb 1
hoveredButton resb 1
rowFlashWasPaused resb 1
rowFlashRows resb BOARD_HEIGHT ; номера строк из последнего события

section .text
; Точка входа оконной версии. Завершает процесс с кодом 0 или 1.
guiStart:
    sub rsp, START_FRAME
.prologEnd:
    call SetProcessDPIAware             ; рабочая область и окно в пикселях экрана
    xor ecx, ecx
    call GetModuleHandleW
    mov [windowClass + WNDCLASSEXW.instance], rax
    xor ecx, ecx
    mov edx, IDC_ARROW
    call LoadCursorW
    mov [windowClass + WNDCLASSEXW.cursor], rax
    lea rax, [className]
    mov [windowClass + WNDCLASSEXW.className], rax
    lea rax, [windowProc]
    mov [windowClass + WNDCLASSEXW.wndProc], rax
    mov dword [windowClass + WNDCLASSEXW.cbSize], WNDCLASSEXW_size
    lea rcx, [windowClass]
    call RegisterClassExW
    test ax, ax
    jz .error

    lea rcx, [frameRect]                ; нулевой RECT даёт размеры рамки
    mov edx, WINDOW_STYLE
    xor r8d, r8d
    xor r9d, r9d
    call AdjustWindowRectEx
    test eax, eax
    jz .error

    mov eax, [frameRect + RECT_RIGHT]
    sub eax, [frameRect + RECT_LEFT]
    add eax, GUI_CLIENT_W
    mov [windowRect + RECT_RIGHT], eax  ; запасной размер при недоступной рабочей области
    mov eax, [frameRect + RECT_BOTTOM]
    sub eax, [frameRect + RECT_TOP]
    add eax, GUI_CLIENT_H
    mov [windowRect + RECT_BOTTOM], eax
    mov ecx, SPI_GETWORKAREA
    xor edx, edx
    lea r8, [workArea]
    xor r9d, r9d
    call SystemParametersInfoW
    test eax, eax
    jz .create
    call readDesktopDpi
    mov ecx, eax
    lea rdx, [workArea]
    mov r8d, [frameRect + RECT_RIGHT]
    sub r8d, [frameRect + RECT_LEFT]
    mov r9d, [frameRect + RECT_BOTTOM]
    sub r9d, [frameRect + RECT_TOP]
    call fitInitialWindow

.create:
    xor ecx, ecx
    lea rdx, [className]
    lea r8, [windowTitle]
    mov r9d, WINDOW_STYLE
    mov eax, [windowRect + RECT_LEFT]
    mov [rsp + 32], eax
    mov eax, [windowRect + RECT_TOP]
    mov [rsp + 40], eax
    mov eax, [windowRect + RECT_RIGHT]  ; ширина с рамкой
    sub eax, [windowRect + RECT_LEFT]
    mov [rsp + 48], eax
    mov eax, [windowRect + RECT_BOTTOM] ; высота с заголовком и рамкой
    sub eax, [windowRect + RECT_TOP]
    mov [rsp + 56], eax
    mov qword [rsp + 64], 0              ; родитель
    mov qword [rsp + 72], 0              ; меню
    mov rax, [windowClass + WNDCLASSEXW.instance]
    mov [rsp + 80], rax
    mov qword [rsp + 88], 0              ; данные создания
    call CreateWindowExW
    test rax, rax
    jz .error
    mov [windowHandle], rax

    call initGameServices
    call resetGame
    mov rcx, [windowHandle]
    mov edx, TIMER_ID
    mov r8d, TIMER_MS
    xor r9d, r9d                       ; Windows передаёт WM_TIMER в windowProc
    call SetTimer
    test rax, rax
    jz .closeOnError
    mov rcx, [windowHandle]
    mov edx, SW_SHOWNORMAL
    call ShowWindow

.loop:
    lea rcx, [message]
    xor edx, edx
    xor r8d, r8d
    xor r9d, r9d
    call GetMessageW
    test eax, eax
    js .closeOnError
    jz .finish
    lea rcx, [message]
    call TranslateMessage
    lea rcx, [message]
    call DispatchMessageW
    jmp .loop

.finish:
    mov ecx, [message + 16]             ; код завершения из MSG.wParam
    call ExitProcess
    int3
.closeOnError:
    mov rcx, [windowHandle]
    call DestroyWindow
.error:
    xor ecx, ecx
    lea rdx, [setupError]
    lea r8, [windowTitle]
    mov r9d, MB_ICONERROR
    call MessageBoxW
    mov ecx, 1
    call ExitProcess
    int3
.end:

; RCX = HWND, EDX = сообщение, R8 = WPARAM, R9 = LPARAM, RAX = LRESULT.
; Общий игровой код меняет состояние. Окно запрашивает кадр при dirty = 1.
windowProc:
    sub rsp, GUI_LOCAL_FRAME
.prologEnd:
    mov [rsp + SAVED_HWND], rcx
    cmp edx, WM_PAINT
    je .paint
    cmp edx, WM_ERASEBKGND
    je .erase
    cmp edx, WM_TIMER
    je .timer
    cmp edx, WM_KEYDOWN
    je .keyDown
    cmp edx, WM_KEYUP
    je .keyUp
    cmp edx, WM_SYSKEYUP
    je .systemRelease
    cmp edx, WM_KILLFOCUS
    je .lostFocus
    cmp edx, WM_MOUSEMOVE
    je .mouseMove
    cmp edx, WM_MOUSELEAVE
    je .mouseLeave
    cmp edx, WM_LBUTTONDOWN
    je .buttonDown
    cmp edx, WM_LBUTTONUP
    je .buttonUp
    cmp edx, WM_CANCELMODE
    je .cancelClick
    cmp edx, WM_CAPTURECHANGED
    je .cancelClick
    cmp edx, WM_SIZE
    je .resize
    cmp edx, WM_DESTROY
    je .destroy
.default:
    call DefWindowProcW
    jmp .return

.paint:
    call paintWindow
    jmp .handled
.erase:
    mov eax, 1                         ; paintWindow сам заполняет фон
    jmp .return
.keyDown:
    mov edx, 1
    jmp .key
.systemRelease:
    ; Alt может превратить отпускание обычной клавиши в WM_SYSKEYUP.
    ; Системные сочетания по-прежнему обрабатывает DefWindowProcW.
    mov [rsp + SAVED_BUTTON], r8
    mov [rsp + 48], r9
    mov ecx, r8d
    xor edx, edx
    call handleKeyRepeat
    mov rcx, [rsp + SAVED_HWND]
    mov edx, WM_SYSKEYUP
    mov r8, [rsp + SAVED_BUTTON]
    mov r9, [rsp + 48]
    jmp .default
.keyUp:
    xor edx, edx
.key:
    mov ecx, r8d
    movzx r8d, r9w                     ; счётчик повторов в младшем слове LPARAM
    call handleKeyRepeat
    cmp byte [quitRequested], 0
    je .update
    mov rcx, [rsp + SAVED_HWND]
    call DestroyWindow
    jmp .handled
.lostFocus:
    call clearKeys
    cmp byte [paused], 0
    jne .handled
    cmp byte [gameOver], 0
    jne .handled
    call togglePause
    jmp .update

.mouseMove:
    mov edx, r9d
    call hitGuiButton
    cmp al, [hoveredButton]
    je .handled
    mov [hoveredButton], al
    test al, al
    jz .invalidate
    mov rax, [rsp + SAVED_HWND]
    mov [mouseTracking + 8], rax
    lea rcx, [mouseTracking]
    call TrackMouseEvent
    jmp .invalidate
.mouseLeave:
    mov byte [hoveredButton], 0
    jmp .invalidate
.buttonDown:
    mov edx, r9d
    call hitGuiButton
    mov [pressedButton], al
    test al, al
    jz .handled
    mov rcx, [rsp + SAVED_HWND]
    call SetCapture
    jmp .handled
.buttonUp:
    cmp byte [pressedButton], 0
    je .handled
    mov edx, r9d
    call hitGuiButton
    xor edx, edx
    cmp al, [pressedButton]
    cmovne eax, edx
    mov [rsp + SAVED_BUTTON], eax      ; ReleaseCapture может вызвать оконную процедуру
    mov byte [pressedButton], 0
    call ReleaseCapture
    mov eax, [rsp + SAVED_BUTTON]
    cmp eax, BUTTON_PAUSE
    je .pause
    cmp eax, BUTTON_RESTART
    jne .handled
    call resetGame
    jmp .update
.pause:
    call togglePause
    jmp .update
.cancelClick:
    mov byte [pressedButton], 0
    jmp .default
.resize:
    mov byte [hoveredButton], 0
    cmp r8, SIZE_MINIMIZED
    je .lostFocus
    jmp .invalidate

.timer:
    cmp r8, TIMER_ID
    jne .handled
.update:
    call advanceGravity
    call updateGameServices
    call updateRowFlash
    cmp byte [dirty], 0
    je .handled
    mov byte [dirty], 0
.invalidate:
    mov rcx, [rsp + SAVED_HWND]
    xor edx, edx                       ; вся клиентская область
    xor r8d, r8d                       ; без отдельного стирания фона
    call InvalidateRect
    jmp .handled

.destroy:
    mov edx, TIMER_ID
    call KillTimer
    call closeGameServices
    call releasePaintResources
    xor ecx, ecx
    call PostQuitMessage
.handled:
    xor eax, eax
.return:
    add rsp, GUI_LOCAL_FRAME
    ret
.end:

; ECX/EDX = доступная ширина/высота, R8 = RECT результата.
; Вписывает исходные пропорции и центрирует рисунок в клиентской области.
fitGuiViewport:
    test ecx, ecx
    jle .empty
    test edx, edx
    jle .empty
    mov r9d, ecx
    mov r10d, edx
    mov eax, ecx
    imul rax, GUI_CLIENT_H
    mov r11d, edx
    imul r11, GUI_CLIENT_W
    cmp rax, r11                       ; сравниваем пропорции без дробей
    jbe .useWidth

    mov rax, r11                       ; ширина = высота * W / H
    xor edx, edx
    mov ecx, GUI_CLIENT_H
    div rcx
    mov edx, r10d
    jmp .center
.useWidth:
    xor edx, edx                      ; высота = ширина * H / W
    mov ecx, GUI_CLIENT_W
    div rcx
    mov edx, eax
    mov eax, r9d
.center:
    mov ecx, 1
    test eax, eax
    cmovz eax, ecx                     ; минимум один пиксель после деления
    test edx, edx
    cmovz edx, ecx
    sub r9d, eax
    shr r9d, 1
    sub r10d, edx
    shr r10d, 1
    mov [r8 + RECT_LEFT], r9d
    mov [r8 + RECT_TOP], r10d
    add eax, r9d
    add edx, r10d
    mov [r8 + RECT_RIGHT], eax
    mov [r8 + RECT_BOTTOM], edx
    ret
.empty:
    mov qword [r8], 0
    mov qword [r8 + 8], 0
    ret

; Без аргументов. EAX = системный DPI, при ошибке — исходные 96.
readDesktopDpi:
    sub rsp, GUI_LOCAL_FRAME
.prologEnd:
    xor ecx, ecx
    call GetDC
    test rax, rax
    jz .fallback
    mov [rsp + 32], rax
    mov rcx, rax
    mov edx, LOGPIXELSY
    call GetDeviceCaps
    mov [rsp + 40], eax
    xor ecx, ecx
    mov rdx, [rsp + 32]
    call ReleaseDC
    mov eax, [rsp + 40]
    test eax, eax
    jg .done
.fallback:
    mov eax, DESIGN_DPI
.done:
    add rsp, GUI_LOCAL_FRAME
    ret
.end:

INITIAL_WORK      equ 32
INITIAL_BORDER_W  equ 40
INITIAL_BORDER_H  equ 44
INITIAL_DPI       equ 48
INITIAL_VIEW      equ 56

; ECX = DPI, RDX = рабочая область, R8D/R9D = размеры рамки.
; Записывает стартовый оконный RECT в windowRect.
fitInitialWindow:
    sub rsp, INITIAL_FRAME
.prologEnd:
    mov [rsp + INITIAL_WORK], rdx
    mov [rsp + INITIAL_BORDER_W], r8d
    mov [rsp + INITIAL_BORDER_H], r9d
    mov [rsp + INITIAL_DPI], ecx
    mov r10d, DESIGN_DPI
    imul eax, ecx, GUI_CLIENT_W
    xor edx, edx
    div r10d
    mov r11d, eax                      ; желаемая ширина при текущем DPI
    imul eax, [rsp + INITIAL_DPI], GUI_CLIENT_H
    xor edx, edx
    div r10d                           ; EAX = желаемая высота

    mov r10, [rsp + INITIAL_WORK]
    mov ecx, [r10 + RECT_RIGHT]
    sub ecx, [r10 + RECT_LEFT]
    sub ecx, [rsp + INITIAL_BORDER_W]
    cmp ecx, r11d
    cmovg ecx, r11d                    ; меньшее из желаемого и доступного
    mov edx, [r10 + RECT_BOTTOM]
    sub edx, [r10 + RECT_TOP]
    sub edx, [rsp + INITIAL_BORDER_H]
    cmp edx, eax
    cmovg edx, eax
    lea r8, [rsp + INITIAL_VIEW]
    call fitGuiViewport

    mov r8d, [rsp + INITIAL_VIEW + RECT_RIGHT]
    sub r8d, [rsp + INITIAL_VIEW + RECT_LEFT]
    jz .done
    add r8d, [rsp + INITIAL_BORDER_W]
    mov r9d, [rsp + INITIAL_VIEW + RECT_BOTTOM]
    sub r9d, [rsp + INITIAL_VIEW + RECT_TOP]
    add r9d, [rsp + INITIAL_BORDER_H]
    mov r10, [rsp + INITIAL_WORK]
    mov ecx, [r10 + RECT_RIGHT]
    sub ecx, [r10 + RECT_LEFT]
    sub ecx, r8d
    shr ecx, 1
    add ecx, [r10 + RECT_LEFT]
    mov [windowRect + RECT_LEFT], ecx
    add ecx, r8d
    mov [windowRect + RECT_RIGHT], ecx
    mov edx, [r10 + RECT_BOTTOM]
    sub edx, [r10 + RECT_TOP]
    sub edx, r9d
    shr edx, 1
    add edx, [r10 + RECT_TOP]
    mov [windowRect + RECT_TOP], edx
    add edx, r9d
    mov [windowRect + RECT_BOTTOM], edx
.done:
    add rsp, INITIAL_FRAME
    ret
.end:

HIT_POINT equ 32
HIT_VIEW  equ 40

; RCX = HWND, EDX = координаты мыши из LPARAM. EAX = номер кнопки или 0.
hitGuiButton:
    sub rsp, GUI_LOCAL_FRAME
.prologEnd:
    mov [rsp + HIT_POINT], edx
    lea rdx, [rsp + HIT_VIEW]
    call GetClientRect
    test eax, eax
    jz .none
    mov ecx, [rsp + HIT_VIEW + RECT_RIGHT]
    mov edx, [rsp + HIT_VIEW + RECT_BOTTOM]
    lea r8, [rsp + HIT_VIEW]
    call fitGuiViewport

    movsx eax, word [rsp + HIT_POINT]
    sub eax, [rsp + HIT_VIEW + RECT_LEFT]
    mov ecx, [rsp + HIT_VIEW + RECT_RIGHT]
    sub ecx, [rsp + HIT_VIEW + RECT_LEFT]
    cmp eax, ecx                       ; за пределами viewport, включая поля
    jae .none
    lea eax, [rax * 2 + 1]             ; берём центр экранного пикселя
    add ecx, ecx
    imul eax, GUI_CLIENT_W
    xor edx, edx
    div ecx                            ; координата X на исходном рисунке
    cmp eax, GUI_SIDE_X
    jb .none
    cmp eax, GUI_SIDE_X + GUI_SIDE_W
    jae .none

    movsx eax, word [rsp + HIT_POINT + 2]
    sub eax, [rsp + HIT_VIEW + RECT_TOP]
    mov ecx, [rsp + HIT_VIEW + RECT_BOTTOM]
    sub ecx, [rsp + HIT_VIEW + RECT_TOP]
    cmp eax, ecx
    jae .none
    lea eax, [rax * 2 + 1]
    add ecx, ecx
    imul eax, GUI_CLIENT_H
    xor edx, edx
    div ecx
    cmp eax, GUI_PAUSE_Y
    jb .none
    cmp eax, GUI_PAUSE_Y + GUI_BUTTON_H
    jb .pause
    cmp eax, GUI_RESTART_Y
    jb .none
    cmp eax, GUI_RESTART_Y + GUI_BUTTON_H
    jae .none
    mov eax, BUTTON_RESTART
    jmp .done
.pause:
    mov eax, BUTTON_PAUSE
    jmp .done
.none:
    xor eax, eax
.done:
    add rsp, GUI_LOCAL_FRAME
    ret
.end:

; Без аргументов и результата. Обновляет время подсветки после ввода
; и по WM_TIMER. Во время паузы счётчик подсветки не растёт.
updateRowFlash:
    sub rsp, GUI_CALL_FRAME
.prologEnd:
    mov al, [rowClearEvent]
    mov byte [rowClearEvent], ROW_EVENT_NONE
    cmp al, ROW_EVENT_RESET
    je .finish
    cmp al, ROW_EVENT_CLEARED
    je .start

    cmp dword [rowFlashAge], ROW_FLASH_MS
    jae .done
    call GetTickCount64
    mov rcx, [rowFlashLastTick]
    mov [rowFlashLastTick], rax
    mov dl, [rowFlashWasPaused]
    mov r8b, [paused]
    mov [rowFlashWasPaused], r8b
    test dl, dl                     ; состояние на прошедшем интервале
    jnz .done

    sub rax, rcx                   ; время от предыдущего обновления
    jz .done
    mov ecx, [rowFlashAge]
    add rax, rcx
    cmp rax, ROW_FLASH_MS
    jae .finish
    mov [rowFlashAge], eax
    jmp .redraw

.start:
    lea rcx, [clearedRows]
    lea rdx, [rowFlashRows]
    mov r8d, BOARD_HEIGHT
    call copyBytes
    call GetTickCount64
    mov [rowFlashLastTick], rax
    mov al, [paused]
    mov [rowFlashWasPaused], al
    mov dword [rowFlashAge], 0
    jmp .redraw
.finish:
    mov dword [rowFlashAge], ROW_FLASH_MS
.redraw:
    mov byte [dirty], 1
.done:
    add rsp, GUI_CALL_FRAME
    ret
.end:

section .pdata rdata align=4
    dd guiStart wrt ..imagebase, guiStart.end wrt ..imagebase, startUnwind wrt ..imagebase
    dd windowProc wrt ..imagebase, windowProc.end wrt ..imagebase, guiLocalUnwind wrt ..imagebase
    dd readDesktopDpi wrt ..imagebase, readDesktopDpi.end wrt ..imagebase, guiLocalUnwind wrt ..imagebase
    dd fitInitialWindow wrt ..imagebase, fitInitialWindow.end wrt ..imagebase, initialUnwind wrt ..imagebase
    dd hitGuiButton wrt ..imagebase, hitGuiButton.end wrt ..imagebase, guiLocalUnwind wrt ..imagebase
    dd updateRowFlash wrt ..imagebase, updateRowFlash.end wrt ..imagebase, guiCallUnwind wrt ..imagebase

section .xdata rdata align=4
startUnwind:
    db 1, guiStart.prologEnd - guiStart, 1, 0
    db guiStart.prologEnd - guiStart, ((START_FRAME - 8) / 8) << 4 | 2
    dw 0
guiLocalUnwind:
    db 1, windowProc.prologEnd - windowProc, 1, 0
    db windowProc.prologEnd - windowProc, ((GUI_LOCAL_FRAME - 8) / 8) << 4 | 2
    dw 0
initialUnwind:
    db 1, fitInitialWindow.prologEnd - fitInitialWindow, 1, 0
    db fitInitialWindow.prologEnd - fitInitialWindow, ((INITIAL_FRAME - 8) / 8) << 4 | 2
    dw 0
guiCallUnwind:
    db 1, updateRowFlash.prologEnd - updateRowFlash, 1, 0
    db updateRowFlash.prologEnd - updateRowFlash, ((GUI_CALL_FRAME - 8) / 8) << 4 | 2
    dw 0
