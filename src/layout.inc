; Размеры общего поля и формат таблицы фигур.
%assign BOARD_WIDTH  12
%assign BOARD_HEIGHT 18
BOARD_SIZE    equ BOARD_WIDTH * BOARD_HEIGHT
ROWS_PER_CHARGE equ 3
ORIENTATION_SHIFT equ 4
ORIENTATION_SIZE  equ 1 << ORIENTATION_SHIFT

; События поля, которые читает оконная версия.
ROW_EVENT_NONE    equ 0
ROW_EVENT_RESET   equ 1
ROW_EVENT_CLEARED equ 2
ROW_FLASH_MS      equ 300
EFFECT_MS         equ 260
REMELT_MS         equ 1400

; Координаты в клиентской области окна. Кнопки используют те же границы
; при рисовании и обработке щелчка.
GUI_CELL      equ 28
GUI_BOARD_X   equ 24
GUI_BOARD_Y   equ 88
GUI_BOARD_W   equ BOARD_WIDTH * GUI_CELL
GUI_BOARD_H   equ BOARD_HEIGHT * GUI_CELL
GUI_SIDE_X    equ GUI_BOARD_X + GUI_BOARD_W + 24
GUI_SIDE_W    equ 222
GUI_CLIENT_W  equ GUI_SIDE_X + GUI_SIDE_W + 24
%if BOARD_HEIGHT >= 18
GUI_CLIENT_H  equ GUI_BOARD_Y + GUI_BOARD_H + 24
%else
GUI_CLIENT_H  equ 616
%endif
GUI_BUTTON_H  equ 38
GUI_PAUSE_Y   equ 411
GUI_RESTART_Y equ 459
BUTTON_PAUSE  equ 1
BUTTON_RESTART equ 2
