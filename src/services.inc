; Общие службы оконной и консольной версии. Тесты игрового ядра могут
; вызывать noteHighScore без инициализации файлов и звукового устройства.
global highScore, soundEnabled
global initGameServices, noteHighScore, updateGameServices, closeGameServices
extern GetEnvironmentVariableW, CreateDirectoryW, CreateFileW, ReadFile
extern DeleteFileW, MoveFileExW, GetLastError, CloseHandle
extern CreateMutexW, ReleaseMutex, LoadLibraryExW, GetProcAddress, FreeLibrary

RECORD_PATH_CHARS  equ 512
RECORD_BYTES       equ 12      ; сигнатура PPL1, счёт и побитовая инверсия счёта
RECORD_MAGIC       equ 'PPL1'
RECORD_RETRY_MS    equ 1500
SOUND_SAMPLE_RATE  equ 8000
SND_ASYNC_MEMORY   equ 1 | 2 | 4  ; ASYNC | NODEFAULT | MEMORY

section .data
soundEnabled db 1

section .bss align=8
recordMutex     resq 1
retryRecordAt   resq 1
soundLibrary    resq 1
playSound       resq 1
highScore       resd 1
recordPath      resw RECORD_PATH_CHARS
recordTempPath  resw RECORD_PATH_CHARS
recordData      resb RECORD_BYTES + 1   ; лишний байт помогает заметить длинный файл
recordPending   resb 1
soundPlaying    resb 1

section .rdata
localDataName   dw __?utf16?__("LOCALAPPDATA"), 0
recordDirectory dw __?utf16?__("\Pereplavka"), 0
directoryBytes  equ $ - recordDirectory
recordFileName  dw __?utf16?__("\record.dat"), 0
recordNameBytes equ $ - recordFileName
recordTempName  dw __?utf16?__("\record.tmp"), 0
recordLockName  dw __?utf16?__("Local\Pereplavka.Record.v1"), 0
soundDllName    dw __?utf16?__("winmm.dll"), 0
soundProcName   db "PlaySoundW", 0

; NASM строит короткие звуки при сборке. Каждый тон задаётся частотой
; и длительностью в мс. У треугольной волны плавные атака и затухание.
%macro TONE 2
    %assign %%samples SOUND_SAMPLE_RATE * %2 / 1000
    %assign %%i 0
    %rep %%samples
        %assign %%phase ((%%i * %1 * 256 / SOUND_SAMPLE_RATE) & 255)
        %if %%phase >= 128
            %assign %%phase 255 - %%phase
        %endif
        %assign %%gain (%%samples - %%i) * 32 / %%samples
        %if %%i < 32
            %assign %%gain %%gain * %%i / 32
        %endif
        db 128 + (%%phase - 64) * %%gain // 64
        %assign %%i %%i + 1
    %endrep
%endmacro

; WAV, моно, 8-битный PCM. Данные остаются в памяти во время воспроизведения.
%macro CUE 3-7
    align 4
%1:
    db 'RIFF'
    dd %%end - %1 - 8
    db 'WAVEfmt '
    dd 16
    dw 1, 1
    dd SOUND_SAMPLE_RATE, SOUND_SAMPLE_RATE
    dw 1, 8
    db 'data'
    dd %%end - %%samples
%%samples:
    %rotate 1
    %rep (%0 - 1) / 2
        TONE %1, %2
        %rotate 2
    %endrep
%%end:
%endmacro

CUE lockCue,    180, 45
CUE clearCue,   523, 55, 659, 55, 784, 90
CUE remeltCue,  440, 48, 880, 80
CUE overCue,    392, 95, 294, 95, 196, 165
CUE refusedCue, 145, 70
CUE enabledCue, 660, 65
soundOffsets:
    dd lockCue - soundOffsets, clearCue - soundOffsets, remeltCue - soundOffsets
    dd overCue - soundOffsets, refusedCue - soundOffsets, enabledCue - soundOffsets
SOUND_COUNT equ ($ - soundOffsets) / 4

section .text
; Без аргументов. Готовим два пути в одном каталоге для атомарной замены.
PROC initRecord
    lea rcx, [localDataName]
    lea rdx, [recordPath]
    mov r8d, RECORD_PATH_CHARS - (directoryBytes + recordNameBytes) / 2
    call GetEnvironmentVariableW
    test eax, eax
    jz .done
    cmp eax, RECORD_PATH_CHARS - (directoryBytes + recordNameBytes) / 2
    jae .done
    lea edx, [rax * 2]
    mov [rsp + 40], edx
    lea rax, [recordPath]
    add rdx, rax
    lea rcx, [recordDirectory]
    mov r8d, directoryBytes
    call copyBytes
    lea rcx, [recordPath]
    xor edx, edx
    call CreateDirectoryW             ; каталог может уже существовать

    mov r8d, [rsp + 40]
    add r8d, directoryBytes - 2       ; без завершающего нуля
    mov [rsp + 40], r8d
    lea rcx, [recordPath]
    lea rdx, [recordTempPath]
    call copyBytes
    lea rcx, [recordFileName]
    lea rdx, [recordPath]
    mov eax, [rsp + 40]
    add rdx, rax
    mov r8d, recordNameBytes
    call copyBytes
    lea rcx, [recordTempName]
    lea rdx, [recordTempPath]
    mov eax, [rsp + 40]
    add rdx, rax
    mov r8d, recordNameBytes
    call copyBytes

    xor ecx, ecx
    xor edx, edx
    lea r8, [recordLockName]
    call CreateMutexW
    mov [recordMutex], rax
    call readRecord
.done:
    RETURN

; Без аргументов. EAX = 1, если можно сохранять. При ошибке доступа
; чужой рекорд может быть выше нашего, поэтому откладываем запись.
PROC readRecord
    lea rcx, [recordPath]
    mov edx, 0x80000000               ; GENERIC_READ
    mov r8d, 5                        ; FILE_SHARE_READ | FILE_SHARE_DELETE
    xor r9d, r9d
    mov dword [rsp + 32], 3           ; OPEN_EXISTING
    mov dword [rsp + 40], 0x80        ; FILE_ATTRIBUTE_NORMAL
    mov qword [rsp + 48], 0
    call CreateFileW
    cmp rax, -1
    jne .read
    call GetLastError
    cmp eax, 2                        ; ERROR_FILE_NOT_FOUND
    je .ready
    jmp .failed
.read:
    mov [rsp + 40], rax
    mov rcx, rax
    lea rdx, [recordData]
    mov r8d, RECORD_BYTES + 1
    lea r9, [rsp + 48]
    mov qword [rsp + 32], 0
    call ReadFile
    mov [rsp + 52], eax
    mov rcx, [rsp + 40]
    call CloseHandle
    cmp dword [rsp + 52], 0
    je .failed
    cmp dword [rsp + 48], RECORD_BYTES
    jne .ready
    cmp dword [recordData], RECORD_MAGIC
    jne .ready
    mov eax, [recordData + 8]
    not eax
    cmp eax, [recordData + 4]
    jne .ready
    cmp eax, [highScore]
    jb .ready
    mov [highScore], eax
    mov byte [recordPending], 0
    mov byte [dirty], 1
.ready:
    mov eax, 1
    jmp .done
.failed:
    xor eax, eax
.done:
    RETURN

; Без аргументов. Обновляем память сразу, даже если следующая команда — R.
noteHighScore:
    mov eax, [score]
    cmp eax, [highScore]
    jbe .done
    mov [highScore], eax
    mov byte [recordPending], 1
.done:
    ret

; ECX = предел ожидания в мс. В игровом цикле не ждём другую копию игры.
; Под блокировкой ещё раз сравниваем результат перед заменой файла.
PROC saveRecord
    cmp byte [recordPending], 0
    je .done
    mov edx, ecx
    mov rcx, [recordMutex]
    test rcx, rcx
    jz .done
    call WaitForSingleObject
    test eax, eax
    jz .locked
    cmp eax, 0x80                     ; WAIT_ABANDONED
    jne .done
.locked:
    call readRecord
    test eax, eax
    jz .unlock
    cmp byte [recordPending], 0
    je .unlock
    mov dword [recordData], RECORD_MAGIC
    mov eax, [highScore]
    mov [recordData + 4], eax
    not eax
    mov [recordData + 8], eax

    lea rcx, [recordTempPath]
    mov edx, 0x40000000               ; GENERIC_WRITE
    xor r8d, r8d
    xor r9d, r9d
    mov dword [rsp + 32], 2           ; CREATE_ALWAYS
    mov dword [rsp + 40], 0x80        ; FILE_ATTRIBUTE_NORMAL
    mov qword [rsp + 48], 0
    call CreateFileW
    cmp rax, -1
    je .unlock
    mov [rsp + 40], rax
    mov rcx, rax
    lea rdx, [recordData]
    mov r8d, RECORD_BYTES
    lea r9, [rsp + 48]
    mov qword [rsp + 32], 0
    call WriteFile
    mov [rsp + 52], eax
    mov rcx, [rsp + 40]
    call CloseHandle
    test eax, eax
    jz .discard
    cmp dword [rsp + 52], 0
    je .discard
    cmp dword [rsp + 48], RECORD_BYTES
    jne .discard
    lea rcx, [recordTempPath]
    lea rdx, [recordPath]
    mov r8d, 1                        ; MOVEFILE_REPLACE_EXISTING
    call MoveFileExW
    test eax, eax
    jz .discard
    mov byte [recordPending], 0
    jmp .unlock
.discard:
    lea rcx, [recordTempPath]
    call DeleteFileW
.unlock:
    mov rcx, [recordMutex]
    call ReleaseMutex
.done:
    RETURN

; Без аргументов. Игра работает и при недоступной библиотеке звука.
PROC initGameServices
    call initRecord
    lea rcx, [soundDllName]
    xor edx, edx
    mov r8d, 0x800                    ; LOAD_LIBRARY_SEARCH_SYSTEM32
    call LoadLibraryExW
    mov [soundLibrary], rax
    test rax, rax
    jz .mute
    mov rcx, rax
    lea rdx, [soundProcName]
    call GetProcAddress
    mov [playSound], rax
    test rax, rax
    jnz .done
.mute:
    mov byte [soundEnabled], 0
.done:
    RETURN

; Без аргументов. Остановить текущий эффект перед выключением звука.
PROC stopGameSound
    cmp byte [soundPlaying], 0
    je .done
    mov byte [soundPlaying], 0
    xor ecx, ecx
    xor edx, edx
    xor r8d, r8d
    call [playSound]
.done:
    RETURN

; Без аргументов. Звук запускается один раз на событие, независимо от FPS.
PROC updateGameServices
    call updateGameEffects
    movzx eax, byte [soundEvent]
    mov byte [soundEvent], 0
    cmp qword [playSound], 0
    jne .available
    ; Нажатие M при недоступном WinMM не должно включить индикатор.
    mov byte [soundEnabled], 0
    jmp .record
.available:
    cmp byte [soundEnabled], 0
    jne .cue
    call stopGameSound
    jmp .record
.cue:
    dec eax
    cmp eax, SOUND_COUNT
    jae .record
    lea rdx, [soundOffsets]
    movsxd rcx, dword [rdx + rax * 4]
    add rcx, rdx
    xor edx, edx
    mov r8d, SND_ASYNC_MEMORY
    call [playSound]
    test eax, eax
    setnz byte [soundPlaying]
.record:
    cmp byte [recordPending], 0
    je .done
    call GetTickCount64
    cmp rax, [retryRecordAt]
    jb .done
    xor ecx, ecx
    call saveRecord
    cmp byte [recordPending], 0
    je .done
    call GetTickCount64
    add rax, RECORD_RETRY_MS
    mov [retryRecordAt], rax
.done:
    RETURN

; Без аргументов. Допустим вызов до инициализации и повторное закрытие.
PROC closeGameServices
    call stopGameSound
    mov rcx, [soundLibrary]
    test rcx, rcx
    jz .record
    mov qword [playSound], 0
    mov qword [soundLibrary], 0
    call FreeLibrary
.record:
    mov ecx, 200
    call saveRecord
    mov rcx, [recordMutex]
    test rcx, rcx
    jz .done
    mov qword [recordMutex], 0
    call CloseHandle
.done:
    RETURN
