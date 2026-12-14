; Тесты вызывают процедуры из того же исходника, что и обе версии игры.
%include "game.asm"

global testCoreStart

TEST_SEED       equ 0x12345678
BAGS_TO_TEST    equ 256
SEQUENCE_LENGTH equ BAGS_TO_TEST * SHAPE_COUNT
ALL_SHAPE_TYPES equ (1 << SHAPE_COUNT) - 1
VERTICAL_DOMINO equ DOMINO * 4 + 1
STRAIGHT_BAR    equ 2 * 4 + 1
BOTTOM_ROW      equ (BOARD_HEIGHT - 1) * BOARD_WIDTH

; Сценарий возвращает R8D = 0 при успехе, иначе RDX/R8D описывают ошибку.
%macro SCENARIO 2
    [section .rdata]
%%name db %2, 13, 10
%%nameLength equ $ - %%name
    [section .data]
    dq %1, %%name
    dd %%nameLength, 0
    [section .text]
    PROC %1
%endmacro

%macro FAIL 1
    [section .rdata]
%%message db "      ", %1, 13, 10
%%messageLength equ $ - %%message
    [section .text]
    lea rdx, [%%message]
    mov r8d, %%messageLength
    jmp .failed
%endmacro

%macro EXPECT_EQ 3
    cmp %1, %2
    je %%ok
    FAIL %3
%%ok:
%endmacro

%macro FINISH 0
    xor r8d, r8d
.failed:
    RETURN
%endmacro

; INPUT_RECORD для консольной клавиши: виртуальный код, число повторов и флаг нажатия.
%macro CONSOLE_KEY 2-3 1
    mov word [recordVirtualKey], %1
    mov word [recordRepeatCount], %2
    mov dword [recordKeyDown], %3
    lea rcx, [consoleKeyRecord]
    call handleEvent
%endmacro

section .rdata
passPrefix db "PASS  "
failPrefix db "FAIL  "
prefixLength equ failPrefix - passPrefix

section .data align=8
testCases:

section .bss
testOutput resq 1
testBytesWritten resd 1
testFailed resd 1
testSequence resb SEQUENCE_LENGTH

section .text
PROC testCoreStart
    mov ecx, STD_OUTPUT_HANDLE
    call GetStdHandle
    mov [testOutput], rax
    lea rax, [testCases]
    mov [rsp + 40], rax
.run:
    mov rax, [rsp + 40]
    cmp qword [rax], 0
    je .done
    call [rax]
    mov [rsp + 32], rdx        ; текст ошибки, если длина ненулевая
    mov [rsp + 48], r8d
    lea rdx, [passPrefix]
    test r8d, r8d
    jz .report
    mov dword [testFailed], 1
    lea rdx, [failPrefix]
.report:
    mov r8d, prefixLength
    call writeTestText
    mov rax, [rsp + 40]
    mov rdx, [rax + 8]
    mov r8d, [rax + 16]
    call writeTestText
    mov r8d, [rsp + 48]
    test r8d, r8d
    jz .next
    mov rdx, [rsp + 32]
    call writeTestText
.next:
    add qword [rsp + 40], 24
    jmp .run
.done:
    mov ecx, [testFailed]
    call ExitProcess
    int3
.end:

; RDX = текст ASCII, R8D = число байт. Ошибка вывода отмечает провал.
PROC writeTestText
    mov rcx, [testOutput]
    lea r9, [testBytesWritten]
    mov qword [rsp + 32], 0
    call WriteFile
    test eax, eax
    jnz .done
    mov dword [testFailed], 1
.done:
    RETURN

; ECX = код клавиши. Имитирует нажатие и отпускание.
PROC pressKey
    mov [rsp + 40], ecx
    mov edx, 1
    call handleKey
    mov ecx, [rsp + 40]
    xor edx, edx
    call handleKey
    RETURN

; RCX = начало массива, EDX = длина. EAX возвращает сумму байтов.
sumCells:
    xor eax, eax
    xor r8d, r8d
.sum:
    movzx r9d, byte [rcx + r8]
    add eax, r9d
    inc r8d
    cmp r8d, edx
    jb .sum
    ret

SCENARIO testShuffledBags, "Five-piece bags and fixed-seed repeat"
    mov dword [randomState], TEST_SEED
    mov dword [bagIndex], SHAPE_COUNT
    mov dword [rsp + 32], 0    ; число уже проверенных фигур
    mov dword [rsp + 40], 0    ; встреченные типы в текущем мешке
    mov dword [rsp + 48], 0    ; встретился другой первый тип
.draw:
    call drawNextShape
    cmp eax, SHAPE_COUNT
    jb .inRange
    FAIL "Shape type is out of range"
.inRange:
    mov ecx, [rsp + 32]
    lea rdx, [testSequence]
    mov [rdx + rcx], al
    cmp dword [bagIndex], 1
    jne .mark
    cmp al, [rdx]
    je .mark
    mov dword [rsp + 48], 1
.mark:
    bts dword [rsp + 40], eax
    inc dword [rsp + 32]
    mov eax, [rsp + 32]
    dec eax
    xor edx, edx
    mov ecx, SHAPE_COUNT
    div ecx
    inc edx
    EXPECT_EQ dword [bagIndex], edx, "Draw did not advance to the expected bag position"
    cmp edx, SHAPE_COUNT
    jne .draw
    EXPECT_EQ dword [rsp + 40], ALL_SHAPE_TYPES, "A bag repeated or skipped a shape type"
    mov dword [rsp + 40], 0
    cmp dword [rsp + 32], SEQUENCE_LENGTH
    jb .draw
    EXPECT_EQ dword [rsp + 48], 1, "All bags began with the same shape type"

    mov dword [randomState], TEST_SEED
    mov dword [bagIndex], SHAPE_COUNT
    mov dword [rsp + 32], 0
.repeat:
    call drawNextShape
    mov ecx, [rsp + 32]
    lea rdx, [testSequence]
    EXPECT_EQ al, byte [rdx + rcx], "The same seed produced a different draw"
    inc dword [rsp + 32]
    cmp dword [rsp + 32], SEQUENCE_LENGTH
    jb .repeat
    FINISH

SCENARIO testSpawnAndPreview, "Spawn and preview across bag boundaries"
    call resetGame
    EXPECT_EQ dword [bagIndex], 4, "Reset did not draw one active and three preview shapes"
    EXPECT_EQ dword [activeX], SPAWN_X, "Active shape spawned at the wrong column"
    EXPECT_EQ dword [activeY], 0, "Active shape spawned below the top"
    movzx eax, byte [shapeBag]
    shl eax, 2
    EXPECT_EQ dword [activeShape], eax, "First bag shape did not become active"
    movzx eax, byte [shapeBag + 1]
    EXPECT_EQ dword [nextShape], eax, "Preview is missing the second bag shape"
    movzx eax, byte [shapeBag + 2]
    EXPECT_EQ dword [previewTail], eax, "Second preview is wrong"
    movzx eax, byte [shapeBag + 3]
    EXPECT_EQ dword [previewTail + 4], eax, "Third preview is wrong"

    mov dword [rsp + 40], 3 * SHAPE_COUNT
.promote:
    mov rax, [previewTail]
    mov [rsp + 32], rax
    mov eax, [nextShape]
    shl eax, 2
    mov [rsp + 48], eax
    call spawnPiece
    mov eax, [rsp + 48]
    EXPECT_EQ dword [activeShape], eax, "The preview did not become the active shape"
    mov eax, [rsp + 32]
    EXPECT_EQ dword [nextShape], eax, "Second preview did not move to first"
    mov eax, [rsp + 36]
    EXPECT_EQ dword [previewTail], eax, "Third preview did not move to second"
    mov ecx, [bagIndex]
    lea rdx, [shapeBag]
    movzx eax, byte [rdx + rcx - 1]
    EXPECT_EQ dword [previewTail + 4], eax, "Last preview does not match the new bag draw"
    EXPECT_EQ byte [gameOver], 0, "Spawn failed on an empty well"
    dec dword [rsp + 40]
    jnz .promote
    FINISH

SCENARIO testCollisions, "Wall, rotation and settled-cell collisions"
    call resetGame
    mov dword [activeShape], VERTICAL_DOMINO
    mov dword [activeX], BOARD_WIDTH - 1
    mov dword [activeY], 2
    mov ecx, VK_RIGHT
    call pressKey
    EXPECT_EQ dword [activeX], BOARD_WIDTH - 1, "Right wall permitted a move"
    mov ecx, VK_UP
    call pressKey
    EXPECT_EQ dword [activeX], BOARD_WIDTH - 1, "Rejected rotation moved the shape"
    EXPECT_EQ dword [activeY], 2, "Rejected rotation changed the row"
    EXPECT_EQ dword [activeShape], VERTICAL_DOMINO, "Rotation crossed the right wall"

    mov ecx, VK_LEFT
    call pressKey
    mov ecx, VK_UP
    call pressKey
    EXPECT_EQ dword [activeX], BOARD_WIDTH - 2, "Move away from the wall failed"
    EXPECT_EQ dword [activeShape], VERTICAL_DOMINO + 1, "Valid rotation did not apply"
    mov byte [board + 3 * BOARD_WIDTH - 3], 1   ; ряд 2, столбец BOARD_WIDTH - 3
    mov ecx, VK_LEFT
    call pressKey
    EXPECT_EQ dword [activeX], BOARD_WIDTH - 2, "Active shape overlapped a settled cell"
    FINISH

SCENARIO testDrops, "Gravity, soft drop and hard drop"
    call resetGame
    mov qword [nextFall], -1    ; заведомо позже показания GetTickCount64
    call advanceGravity
    EXPECT_EQ dword [activeY], 0, "Gravity acted before its deadline"
    mov qword [nextFall], 0
    call advanceGravity
    EXPECT_EQ dword [activeY], 1, "Gravity did not step after its deadline"
    mov ecx, VK_DOWN
    call pressKey
    EXPECT_EQ dword [activeY], 2, "Down did not perform one soft-drop step"

    mov eax, [nextShape]
    shl eax, 2
    mov [rsp + 40], eax
    mov ecx, VK_SPACE
    call pressKey
    mov eax, [rsp + 40]
    EXPECT_EQ dword [activeShape], eax, "Hard drop did not promote the preview"
    EXPECT_EQ dword [activeY], 0, "The new shape did not start at the top"
    EXPECT_EQ dword [bagIndex], 5, "Hard drop did not advance the bag once"
    lea rcx, [board + BOTTOM_ROW]
    mov edx, BOARD_WIDTH
    call sumCells
    test eax, eax
    jnz .settled
    FAIL "Hard drop did not leave any cells on the floor"
.settled:
    FINISH

SCENARIO testConsoleRepeat, "Console key repeat counts and one-shot actions"
    call resetGame
    mov dword [activeShape], DOMINO * 4
    CONSOLE_KEY VK_LEFT, 5
    EXPECT_EQ dword [activeX], SPAWN_X - 5, "One record with five Left repeats did not move five cells"
    CONSOLE_KEY VK_RIGHT, 65535
    EXPECT_EQ dword [activeX], BOARD_WIDTH - 2, "Large Right repeat crossed or stopped short of the wall"
    CONSOLE_KEY VK_DOWN, 5
    EXPECT_EQ dword [activeY], 5, "One record with five Down repeats did not move five rows"
    CONSOLE_KEY VK_DOWN, 0
    EXPECT_EQ dword [activeY], 6, "Zero-repeat key down did not act once"

    CONSOLE_KEY 'P', 4
    CONSOLE_KEY 'P', 2
    CONSOLE_KEY 'P', 1, 0
    EXPECT_EQ byte [paused], 1, "Holding Pause did not toggle exactly once"
    CONSOLE_KEY VK_DOWN, 65535
    EXPECT_EQ dword [activeY], 6, "Down repeats moved while paused"
    CONSOLE_KEY 'P', 2
    CONSOLE_KEY 'P', 1, 0
    EXPECT_EQ byte [paused], 0, "Pause did not toggle on the next press"

    CONSOLE_KEY VK_SPACE, 5
    CONSOLE_KEY VK_SPACE, 3
    CONSOLE_KEY VK_SPACE, 1, 0
    EXPECT_EQ dword [bagIndex], 5, "Holding Space did not lock exactly one piece"

    CONSOLE_KEY 'P', 1
    lea rcx, [focusRecord]
    call handleEvent
    CONSOLE_KEY 'P', 1
    CONSOLE_KEY 'P', 1, 0
    EXPECT_EQ byte [paused], 0, "Focus loss kept a one-shot key pressed"
    mov byte [consoleTooSmall], 1
    CONSOLE_KEY VK_DOWN, 5
    CONSOLE_KEY 'P', 1
    mov byte [consoleTooSmall], 0
    EXPECT_EQ dword [activeY], 0, "Small console allowed movement"
    EXPECT_EQ byte [paused], 0, "Small console changed pause state"

    mov dword [randomState], TEST_SEED
    call resetGame
    mov eax, [randomState]
    mov [rsp + 40], eax
    mov dword [randomState], TEST_SEED
    CONSOLE_KEY 'R', 4
    CONSOLE_KEY 'R', 2
    CONSOLE_KEY 'R', 1, 0
    mov eax, [rsp + 40]
    EXPECT_EQ dword [randomState], eax, "Holding Restart did not begin exactly one game"
    FINISH

SCENARIO testRowClear, "Two adjacent rows, compaction, score and charge"
    call resetGame
    ; Две нижние строки почти полны: вертикальное домино займёт столбец 0.
    lea rax, [board + BOTTOM_ROW - BOARD_WIDTH]
    mov ecx, 1
.fillPair:
    mov byte [rax + rcx], 1
    mov byte [rax + rcx + BOARD_WIDTH], 1
    inc ecx
    cmp ecx, BOARD_WIDTH
    jb .fillPair
    mov byte [board + BOTTOM_ROW - 2 * BOARD_WIDTH + 4], 1
    mov byte [board + BOTTOM_ROW - 3 * BOARD_WIDTH + 7], 1
    mov dword [activeX], 0
    mov dword [activeShape], VERTICAL_DOMINO
    mov ecx, VK_SPACE
    call pressKey
    EXPECT_EQ byte [rowClearEvent], ROW_EVENT_CLEARED, "No clear event was published"
    EXPECT_EQ byte [clearedRows + BOARD_HEIGHT - 2], 1, "First source row was not marked"
    EXPECT_EQ byte [clearedRows + BOARD_HEIGHT - 1], 1, "Second source row was not marked"
    lea rcx, [clearedRows]
    mov edx, BOARD_HEIGHT
    call sumCells
    EXPECT_EQ eax, 2, "The event marked more than two rows"
    EXPECT_EQ byte [board + BOTTOM_ROW + 4], 1, "First marker did not drop two rows"
    EXPECT_EQ byte [board + BOTTOM_ROW - BOARD_WIDTH + 7], 1, "Second marker did not drop two rows"
    lea rcx, [board]
    mov edx, BOARD_SIZE
    call sumCells
    EXPECT_EQ eax, 2, "Compaction left extra settled cells"
    EXPECT_EQ dword [score], 3 * POINTS_PER_ROW, "Two rows did not earn the double-clear bonus"
    EXPECT_EQ dword [totalRows], 2, "Bonus changed the actual row count"
    EXPECT_EQ byte [soundEvent], 2, "Clearing rows did not request the clear sound"
    EXPECT_EQ dword [charges], 0, "Two rows already awarded a charge"
    call clearRows
    EXPECT_EQ eax, 0, "A second scan cleared another row"
    EXPECT_EQ byte [rowClearEvent], ROW_EVENT_CLEARED, "An empty scan dropped a pending event"

    ; Ещё один ряд завершает горизонтальное домино.
    lea rax, [board + BOTTOM_ROW]
    mov ecx, 2
.fillLast:
    mov byte [rax + rcx], 1
    inc ecx
    cmp ecx, BOARD_WIDTH
    jb .fillLast
    mov dword [activeX], 0
    mov dword [activeShape], DOMINO * 4
    mov ecx, VK_SPACE
    call pressKey
    EXPECT_EQ byte [clearedRows + BOARD_HEIGHT - 2], 0, "New event retained a stale row flag"
    EXPECT_EQ byte [clearedRows + BOARD_HEIGHT - 1], 1, "Third source row was not marked"
    EXPECT_EQ dword [score], 4 * POINTS_PER_ROW, "Third row did not add points"
    EXPECT_EQ dword [charges], 1, "Three rows did not award one charge"
    EXPECT_EQ dword [rowsTowardCharge], 0, "Awarded charge left a row in the counter"
    FINISH

SCENARIO testRemelt, "Remelt rejects collisions and spends one charge on success"
    call resetGame
    mov dword [charges], 1
    mov dword [activeShape], STRAIGHT_BAR
    mov dword [activeX], BOARD_WIDTH - 1
    mov dword [activeY], 2
    mov ecx, 'C'
    call pressKey
    EXPECT_EQ dword [charges], 1, "Wall collision consumed the charge"
    EXPECT_EQ dword [activeShape], STRAIGHT_BAR, "Remelt crossed the wall"
    EXPECT_EQ byte [remeltStatus], 4, "Wall rejection needs a message"

    mov dword [activeX], 4
    mov byte [board + 2 * BOARD_WIDTH + 5], 1
    mov ecx, 'C'
    call pressKey
    EXPECT_EQ dword [charges], 1, "Settled-cell collision consumed the charge"
    EXPECT_EQ dword [activeShape], STRAIGHT_BAR, "Remelt overlapped a settled cell"
    EXPECT_EQ byte [remeltStatus], 4, "Occupied cell needs a message"

    mov byte [board + 2 * BOARD_WIDTH + 5], 0
    mov ecx, 'C'
    call pressKey
    EXPECT_EQ dword [activeShape], DOMINO * 4, "Valid remelt did not create a horizontal domino"
    EXPECT_EQ dword [charges], 0, "Valid remelt did not consume one charge"
    EXPECT_EQ dword [activeX], 4, "Remelt changed the column"
    EXPECT_EQ dword [activeY], 2, "Remelt changed the row"
    EXPECT_EQ byte [remeltStatus], 1, "Successful remelt needs a message"
    EXPECT_EQ byte [effectKind], 2, "Missing remelt animation"
    EXPECT_EQ byte [soundEvent], 3, "Missing remelt sound"
    EXPECT_EQ word [effectCells + 2 * BOARD_WIDTH + 4], 0x0101, "Remelt mask misplaced"
    mov dword [charges], 1
    mov ecx, 'C'
    call pressKey
    EXPECT_EQ byte [remeltStatus], 3, "Already-domino feedback missing"
    EXPECT_EQ dword [charges], 1, "Domino spent a charge"

    mov dword [charges], 0
    mov dword [activeShape], STRAIGHT_BAR
    mov ecx, 'C'
    call pressKey
    EXPECT_EQ dword [activeShape], STRAIGHT_BAR, "Remelt succeeded without a charge"
    EXPECT_EQ dword [charges], 0, "Charge counter underflowed"
    EXPECT_EQ byte [remeltStatus], 2, "No-charge feedback missing"
    EXPECT_EQ byte [soundEvent], 5, "Missing rejection sound"
    FINISH

SCENARIO testProjection, "Ghost, hard drop, landing and paused effects"
    call resetGame
    mov dword [activeShape], DOMINO * 4
    mov dword [activeX], 3
    mov byte [board + 8 * BOARD_WIDTH + 4], 1
    call findLandingY
    EXPECT_EQ eax, 7, "Ghost went through an obstacle"
    call composeDisplayBoard
    EXPECT_EQ dword [activeY], 0, "Projection changed the actual row"
    EXPECT_EQ word [displayBoard + 3], 0x0202, "Ghost overwrote active cells"
    EXPECT_EQ word [displayBoard + 7 * BOARD_WIDTH + 3], 0x0303, "Ghost did not reach target"
    EXPECT_EQ word [board + 7 * BOARD_WIDTH + 3], 0, "Projection modified the well"
    mov dword [activeY], 7
    call composeDisplayBoard
    EXPECT_EQ word [displayBoard + 7 * BOARD_WIDTH + 3], 0x0202, "Resting piece hidden by its ghost"
    mov dword [activeY], 0
    call dropPiece
    EXPECT_EQ word [board + 7 * BOARD_WIDTH + 3], 0x0101, "Hard drop missed the projected cells"
    EXPECT_EQ byte [effectKind], 1, "Landing effect missing"
    EXPECT_EQ byte [soundEvent], 1, "Landing sound missing"
    EXPECT_EQ word [effectCells + 7 * BOARD_WIDTH + 3], 0x0101, "Landing mask misplaced"
    mov byte [paused], 1
    mov byte [remeltStatus], 2
    mov dword [feedbackLeft], REMELT_MS
    mov qword [effectsTick], 0
    call updateGameEffects
    EXPECT_EQ dword [effectAge], 0, "Pause advanced the landing animation"
    EXPECT_EQ dword [feedbackLeft], REMELT_MS, "Pause consumed feedback"
    call togglePause
    sub qword [effectsTick], REMELT_MS + 1
    call updateGameEffects
    EXPECT_EQ byte [effectKind], 0, "Landing animation failed to finish"
    EXPECT_EQ byte [remeltStatus], 0, "Feedback did not expire"
    FINISH

SCENARIO testLevels, "Scoring, level thresholds, speed floor, record and mute"
    call resetGame
    EXPECT_EQ dword [level], 1, "New game did not start at level 1"
    EXPECT_EQ dword [fallInterval], FALL_MS, "Wrong initial speed"
    mov dword [totalRows], ROWS_PER_LEVEL - 1
    mov dword [rowsTowardCharge], 2
    mov eax, 3
    call awardRows
    EXPECT_EQ dword [score], 6 * POINTS_PER_ROW, "Triple-clear bonus missing"
    EXPECT_EQ dword [highScore], 6 * POINTS_PER_ROW, "Record did not follow score"
    EXPECT_EQ dword [level], 2, "Crossed level threshold without promotion"
    EXPECT_EQ dword [fallInterval], FALL_MS - LEVEL_STEP_MS, "Level did not shorten deadline"
    EXPECT_EQ dword [charges], 1, "Bonus gave extra charges"
    EXPECT_EQ dword [rowsTowardCharge], 2, "Partial progress lost"
    mov dword [totalRows], 200
    mov eax, 1
    call awardRows
    EXPECT_EQ dword [fallInterval], MIN_FALL_MS, "Speed exceeded the limit"
    mov ecx, 'M'
    call pressKey
    EXPECT_EQ byte [soundEnabled], 0, "Mute key failed"
    call resetGame
    EXPECT_EQ dword [highScore], 7 * POINTS_PER_ROW, "Restart lost high score"
    EXPECT_EQ dword [totalRows], 0, "Restart kept cleared rows"
    EXPECT_EQ dword [fallInterval], FALL_MS, "Restart did not restore speed"
    EXPECT_EQ byte [soundEnabled], 0, "Restart unmuted sound"
    mov ecx, 'M'
    call pressKey
    EXPECT_EQ byte [soundEnabled], 1, "Unmute key failed"
    EXPECT_EQ byte [soundEvent], 6, "Unmute cue missing"
    ; В тесте ядра WinMM не загружается. Кадр не должен обещать звук.
    call updateGameServices
    EXPECT_EQ byte [soundEnabled], 0, "Missing WinMM left the sound indicator on"
    EXPECT_EQ byte [soundEvent], 0, "Sound request survived processing"
    FINISH

SCENARIO testPauseAndGameOver, "Pause, blocked spawn, restart and exit"
    call resetGame
    mov ecx, 'P'
    call pressKey
    EXPECT_EQ byte [paused], 1, "Pause key did not pause"
    mov qword [nextFall], 0
    call advanceGravity
    mov ecx, VK_DOWN
    call pressKey
    EXPECT_EQ dword [activeY], 0, "A paused game moved the active shape"
    mov ecx, 'P'
    call pressKey
    EXPECT_EQ byte [paused], 0, "Second pause key did not resume"
    mov ecx, VK_DOWN
    call pressKey
    EXPECT_EQ dword [activeY], 1, "Resumed game still prevented movement"

    ; Следующее домино не помещается из-за клетки в стартовом столбце.
    mov byte [board + SPAWN_X], 1
    mov dword [activeX], 0
    mov dword [activeShape], DOMINO * 4
    mov dword [nextShape], DOMINO
    mov ecx, VK_SPACE
    call pressKey
    EXPECT_EQ byte [gameOver], 1, "Blocked spawn did not end the game"
    EXPECT_EQ byte [soundEvent], 4, "Game-over sound missing"

    mov dword [score], POINTS_PER_ROW
    mov dword [charges], 1
    mov ecx, 'R'
    call pressKey
    EXPECT_EQ byte [gameOver], 0, "Restart did not leave game over"
    EXPECT_EQ byte [rowClearEvent], ROW_EVENT_RESET, "Restart did not publish a reset event"
    EXPECT_EQ dword [score], 0, "Restart retained the score"
    EXPECT_EQ dword [charges], 0, "Restart retained a charge"
    lea rcx, [board]
    mov edx, BOARD_SIZE
    call sumCells
    EXPECT_EQ eax, 0, "Restart retained settled cells"
    mov ecx, VK_ESCAPE
    call pressKey
    EXPECT_EQ byte [quitRequested], 1, "Escape did not request exit"
    FINISH

section .data
    dq 0

focusRecord:
    dw FOCUS_EVENT, 0
    dd 0, 0, 0, 0

consoleKeyRecord:
    dw KEY_EVENT, 0           ; тип записи и выравнивание перед KEY_EVENT_RECORD
recordKeyDown dd 0
recordRepeatCount dw 0
recordVirtualKey dw 0
    dw 0, 0                   ; scan code и символ UTF-16
    dd 0                      ; состояние модификаторов
