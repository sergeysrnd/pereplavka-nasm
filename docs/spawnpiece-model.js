(() => {
  "use strict";

  const boardWidth = 12;
  const boardHeight = 18;
  const spawnX = (boardWidth - 2) / 2;
  const stackFrame = 56;
  const returnAddressSize = 8;
  const fallMs = 650;
  const sampleTick = 1000;
  const cornerOrientation = 4;
  const orientationOffsets = { [cornerOrientation]: [[0, 0], [0, 1], [1, 1]] };
  const shapeBag = [1, 0, 4, 2, 3];

  const scenarios = {
    fits: { label: "Стартовая позиция свободна", occupiedCells: [] },
    occupied: { label: "Клетка (5, 1) занята", occupiedCells: [[5, 1]] }
  };

  function cellsAt(x, y, orientation) {
    return orientationOffsets[orientation].map(([dx, dy]) => [x + dx, y + dy]);
  }

  function inBoard(x, y) {
    return x >= 0 && x < boardWidth && y >= 0 && y < boardHeight;
  }

  function zeroFlag(state, value) {
    state.flags.zf = Number(value === 0);
  }

  function enterFrame(state, procedure) {
    state.registers.rspOffset -= stackFrame;
    state.flags.zf = 0;
    return "Макрос PROC в " + procedure + " выделяет 56 байт на стеке. Адрес RSP остаётся ненулевым.";
  }

  function leaveFrame(state, procedure) {
    state.registers.rspOffset += stackFrame;
    state.flags.zf = 0;
    return "Макрос RETURN в " + procedure + " освобождает 56 байт. Сложение даёт ненулевой адрес, поэтому ZF = 0.";
  }

  function clearInputRegisters(state) {
    state.registers.ecx = null;
    state.registers.edx = null;
    state.registers.r8d = null;
  }

  function checkCandidate(state) {
    const { ecx, edx, r8d } = state.registers;
    state.candidateCells = cellsAt(ecx, edx, r8d);
    state.blockingCell = state.candidateCells.find(([x, y]) =>
      !inBoard(x, y) || state.board[y * boardWidth + x] !== 0
    ) ?? null;
    state.canPlaceResult = Number(state.blockingCell === null);
    state.registers.rax = state.canPlaceResult;
    zeroFlag(state, state.canPlaceResult);
    if (state.blockingCell) {
      const [x, y] = state.blockingCell;
      if (!inBoard(x, y)) {
        return "Шаг с обходом canPlace. Клетка (" + x + ", " + y + ") выходит за границу. EAX = 0. ECX, EDX и R8D сохранены.";
      }
      return "Шаг с обходом canPlace. Проверка останавливается на занятой клетке (" +
        x + ", " + y + "), board[" + (y * boardWidth + x) + "] = 1. EAX = 0. ECX, EDX и R8D сохранены.";
    }
    return "Шаг с обходом canPlace. Все три клетки свободны и лежат в поле. EAX = 1. ECX, EDX и R8D сохранены.";
  }

  // Строки 36, 44 и 45 взяты из определений PROC и RETURN.
  // Ключи различают их развёртки в двух процедурах.
  const rows = [
    [281, "PROC spawnPiece"],
    ["spawn-prologue", "    sub rsp, STACK_FRAME", state => enterFrame(state, "spawnPiece"), 36],
    [282, "    mov r8d, [nextShape]", state => {
      state.registers.r8d = state.memory.nextShape;
      return "Читаем номер типа из предпросмотра. В R8D попадает 1, номер уголка.";
    }],
    [283, "    shl r8d, 2", state => {
      state.registers.r8d = (state.registers.r8d << 2) >>> 0;
      zeroFlag(state, state.registers.r8d);
      return "Умножаем номер типа на четыре. Индекс ориентации уголка равен 4.";
    }],
    [284, "    mov ecx, SPAWN_X", state => {
      state.registers.ecx = spawnX;
      return "Записываем стартовый столбец 5 в ECX. MOV сохраняет флаги.";
    }],
    [285, "    xor edx, edx", state => {
      state.registers.edx = 0;
      zeroFlag(state, state.registers.edx);
      return "Стартовая строка равна нулю. XOR даёт EDX = 0 и ZF = 1.";
    }],
    [286, "    call tryPlace", state => {
      state.registers.rspOffset -= returnAddressSize;
      state.pc = "try-prologue";
      return "Входим в tryPlace с ECX = 5, EDX = 0 и R8D = 4. CALL кладёт на стек адрес возврата к строке 287.";
    }],
    [287, "    test eax, eax", state => {
      zeroFlag(state, state.registers.rax);
      return "Снова проверяем результат размещения. TEST даёт ZF = " + state.flags.zf + ".";
    }],
    [288, "    setz byte [gameOver]", state => {
      state.memory.gameOver = state.flags.zf;
      return state.memory.gameOver === 1
        ? "ZF = 1, значит кандидат отклонён. SETZ записывает 1 в gameOver."
        : "ZF = 0, значит кандидат размещён. SETZ записывает 0 в gameOver.";
    }],
    [289, "    call advancePreview", state => {
      const index = state.memory.bagIndex;
      state.registers.ecx = index;
      state.registers.edx = "shapeBag";
      state.registers.rax = state.memory.previewTail[0];
      state.memory.previewTail = [state.memory.previewTail[1], shapeBag[index]];
      state.memory.bagIndex++;
      state.flags.zf = 0;
      return "advancePreview возвращает домино из очереди в EAX. Крест сдвигается вперёд, а drawNextShape берёт полоску из shapeBag[3]. Теперь bagIndex = 4.";
    }],
    [290, "    mov [nextShape], eax", state => {
      state.memory.nextShape = state.registers.rax;
      return "Записываем 0 в nextShape. Предпросмотр обновляется и после отказа на старте.";
    }],
    [291, "    mov byte [dirty], 1", state => {
      state.memory.dirty = 1;
      return "Отмечаем, что нужен новый кадр. При отказе на нём можно показать конец игры.";
    }],
    [292, "    call resetFallTimer", state => {
      const deadline = sampleTick + fallMs;
      clearInputRegisters(state);
      state.registers.ecx = fallMs;
      state.registers.rax = deadline;
      state.memory.nextFall = deadline;
      state.flags.zf = 0;
      return "Шаг с обходом resetFallTimer. В примере GetTickCount64 вернула 1000 мс. Срок падения равен 1000 + 650 = 1650 мс.";
    }],
    [293, "    RETURN"],
    ["spawn-restore", "    add rsp, STACK_FRAME", state => leaveFrame(state, "spawnPiece"), 44],
    ["spawn-ret", "    ret", state => {
      state.registers.rspOffset += returnAddressSize;
      state.pc = null;
      return "Выходим из spawnPiece. Новая фигура размещена только в успешном сценарии. Предпросмотр, dirty и срок обновлены в обоих.";
    }, 45],
    [428, "PROC tryPlace"],
    ["try-prologue", "    sub rsp, STACK_FRAME", state => enterFrame(state, "tryPlace"), 36],
    [429, "    call canPlace", checkCandidate],
    [430, "    test eax, eax", state => {
      zeroFlag(state, state.registers.rax);
      return "Проверяем EAX. Нулевой результат даёт ZF = 1, единица даёт ZF = 0.";
    }],
    [431, "    jz .done", state => {
      if (state.flags.zf === 1) {
        state.pc = "try-restore";
        return "ZF = 1. Переход к .done пропускает записи activeX, activeY, activeShape и dirty.";
      }
      return "ZF = 0. Клетки прошли проверку, теперь можно сохранить новое состояние.";
    }],
    [432, "    mov [activeX], ecx", state => {
      state.memory.activeX = state.registers.ecx;
      return "В память activeX записываем столбец 5.";
    }],
    [433, "    mov [activeY], edx", state => {
      state.memory.activeY = state.registers.edx;
      return "В память activeY записываем строку 0.";
    }],
    [434, "    mov [activeShape], r8d", state => {
      state.memory.activeShape = state.registers.r8d;
      state.committed = true;
      return "В память activeShape записываем 4. Все три поля описывают новый активный уголок.";
    }],
    [435, "    mov byte [dirty], 1", state => {
      state.memory.dirty = 1;
      return "Успешное размещение отмечает dirty = 1.";
    }],
    [436, ".done:"],
    [437, "    RETURN"],
    ["try-restore", "    add rsp, STACK_FRAME", state => leaveFrame(state, "tryPlace"), 44],
    ["try-ret", "    ret", state => {
      state.registers.rspOffset += returnAddressSize;
      state.pc = 287;
      return "Возвращаемся в spawnPiece к строке 287. EAX по-прежнему хранит результат tryPlace.";
    }, 45]
  ];

  const source = rows.map(([key, text, action, lineNumber = key]) =>
    [key, text, Boolean(action), lineNumber]
  );
  const instructions = rows.filter(([, , action]) => Boolean(action));
  const actions = new Map(instructions.map(([key, , action]) => [key, action]));
  const successor = new Map(instructions.map(([key], index) =>
    [key, instructions[index + 1]?.[0] ?? null]
  ));

  function initialState(key) {
    const scenario = scenarios[key];
    const board = new Uint8Array(boardWidth * boardHeight);
    for (const [x, y] of scenario.occupiedCells) board[y * boardWidth + x] = 1;
    return {
      pc: "spawn-prologue",
      lastLine: null,
      explanation: "Уголок уже в предпросмотре. Старые поля activeX, activeY и activeShape показаны как значения в памяти до попытки.",
      flags: { zf: null },
      registers: { ecx: null, edx: null, r8d: null, rax: null, rspOffset: 0 },
      memory: {
        activeX: 3,
        activeY: 12,
        activeShape: 0,
        nextShape: 1,
        previewTail: [0, 4],
        gameOver: 0,
        dirty: 0,
        nextFall: 900,
        bagIndex: 3
      },
      board,
      candidateCells: cellsAt(spawnX, 0, cornerOrientation),
      occupiedCells: scenario.occupiedCells,
      blockingCell: null,
      canPlaceResult: null,
      committed: false
    };
  }

  function execute(state) {
    if (state.pc === null) return state;
    const next = {
      ...state,
      lastLine: state.pc,
      pc: successor.get(state.pc),
      flags: { ...state.flags },
      registers: { ...state.registers },
      memory: { ...state.memory }
    };
    next.explanation = actions.get(state.pc)(next);
    return next;
  }

  function hex(value, width) {
    return "0x" + value.toString(16).toUpperCase().padStart(width, "0");
  }

  function register32(value) {
    return value === null ? "—" : value + " · " + hex(value, 8);
  }

  function stackPointer(offset) {
    if (offset === 0) return "RSP₀";
    return "RSP₀ " + (offset < 0 ? "− " : "+ ") + Math.abs(offset);
  }

  function registerRows(state) {
    const { ecx, edx, r8d, rax, rspOffset } = state.registers;
    return {
      ECX: register32(ecx),
      EDX: edx === "shapeBag" ? "младшие 32 бита shapeBag" : register32(edx),
      R8D: register32(r8d),
      EAX: register32(rax),
      RAX: rax === null ? "—" : hex(rax, 16),
      RSP: stackPointer(rspOffset)
    };
  }

  function memoryRows(state) {
    return Object.fromEntries(Object.entries(state.memory).map(([name, value]) =>
      [name, String(value)]
    ));
  }

  window.spawnPieceTraceModel = { source, scenarios, initialState, execute, registerRows, memoryRows };
})();
