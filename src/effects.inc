; Краткие эффекты идут параллельно игре. Маска всегда описывает
; снимок фигуры в момент события, даже когда уже падает следующая.
global effectKind, effectAge, effectCells, remeltStatus

section .bss align=8
effectsTick   resq 1
effectAge     resd 1
feedbackLeft  resd 1
effectKind    resb 1        ; 0 — нет, 1 — посадка, 2 — переплавка
remeltStatus  resb 1        ; 1 — успех, 2 — нет заряда, 3 — домино, 4 — занято
soundEvent    resb 1        ; запрос звука обрабатывается один раз за цикл
effectCells   resb BOARD_SIZE

section .text
; ECX = вид эффекта. Запоминает координаты до смены активной фигуры.
PROC startPieceEffect
    mov [rsp + 40], ecx
    call updateGameEffects
    mov eax, [rsp + 40]
    mov [effectKind], al
    mov dword [effectAge], 0
    lea rcx, [effectCells]
    xor eax, eax
.clear:
    mov byte [rcx + rax], 0
    inc eax
    cmp eax, BOARD_SIZE
    jb .clear
    mov edx, 1
    call paintPiece
    RETURN

; Без аргументов. Обновляет таймеры, запрашивает кадр при изменении.
; Вызов до переключения паузы исключает время, проведённое на паузе.
PROC updateGameEffects
    call GetTickCount64
    mov rdx, [effectsTick]
    mov [effectsTick], rax
    cmp byte [paused], 0
    jne .done
    sub rax, rdx
    jz .done
    cmp byte [effectKind], 0
    je .feedback
    mov byte [dirty], 1
    mov ecx, [effectAge]
    add rcx, rax
    cmp rcx, EFFECT_MS
    jb .saveAge
    mov byte [effectKind], 0
    mov ecx, EFFECT_MS
.saveAge:
    mov [effectAge], ecx
.feedback:
    cmp byte [remeltStatus], 0
    je .done
    mov ecx, [feedbackLeft]
    cmp rax, rcx
    jae .expire
    sub [feedbackLeft], eax
    jmp .done
.expire:
    mov byte [remeltStatus], 0
    mov dword [feedbackLeft], 0
    mov byte [dirty], 1
.done:
    RETURN
