(() => {
  "use strict";

  const boardWidth = 12;
  const boardHeight = 18;
  const orientationShift = 4;
  const cornerOrientation = 4;
  const cornerOffset = cornerOrientation << orientationShift;
  const cornerCells = [[0, 0], [0, 1], [1, 1]];
  const cornerBytes = new Uint8Array(1 << orientationShift);
  cornerBytes.set([...cornerCells.flat(), 255, 0]);

  const scenarios = {
    fits: { x: 5, occupied: null },
    occupied: { x: 5, occupied: [5, 1] },
    edge: { x: 11, occupied: null }
  };

  function resultFlags(state, result, carry, signBit = 0x80000000) {
    state.flags = {
      cf: Number(carry),
      zf: Number(result === 0),
      sf: Number((result & signBit) !== 0)
    };
  }

  function compare(state, left, right, byte = false) {
    const difference = (left - right) >>> 0;
    resultFlags(
      state,
      byte ? difference & 0xff : difference,
      left < right,
      byte ? 0x80 : 0x80000000
    );
  }

  function add32(state, left, right) {
    const sum = left + right;
    const result = sum >>> 0;
    resultFlags(state, result, sum > 0xffffffff);
    return result;
  }

  function jumpIf(state, flag, value, target, taken, skipped) {
    if (state.flags[flag] !== value) return skipped;
    state.pc = target;
    return taken;
  }

  function address(symbol, offset) {
    return offset === 0 ? symbol : symbol + " + " + offset;
  }

  function addToShapePointer(state, offset) {
    state.r11Offset += offset;
    // Указатель остаётся ненулевым положительным адресом в пользовательском PE-модуле.
    state.flags = { cf: 0, zf: 0, sf: 0 };
  }

  // Команды и метки идут в порядке исходника src/game.asm.
  // Третий элемент есть только у строк, которые выполняет процессор.
  const source = [
    [397, "canPlace:"],
    [398, "    mov eax, r8d", state => {
      state.rax = state.r8d;
      return "Копируем индекс ориентации 4 из R8D в EAX. Запись EAX обнуляет старшие 32 бита RAX.";
    }],
    [399, "    shl eax, ORIENTATION_SHIFT", state => {
      const original = state.rax;
      state.rax = (original << orientationShift) >>> 0;
      resultFlags(state, state.rax, (original >>> (32 - orientationShift)) & 1);
      return "Сдвиг на 4 бита умножает индекс на 16. Получаем смещение 64 байта в таблице.";
    }],
    [400, "    lea r11, [shapeTable]", state => {
      state.r11Offset = 0;
      return "В R11 попадает адрес shapeTable. LEA вычисляет адрес и сохраняет флаги.";
    }],
    [401, "    add r11, rax", state => {
      addToShapePointer(state, state.rax);
      return "Складываем адрес таблицы и смещение 64. R11 указывает на первые координаты уголка.";
    }],
    [402, ".cell:"],
    [403, "    movsx r9d, byte [r11]", state => {
      const byte = cornerBytes[state.r11Offset - cornerOffset];
      const dx = byte < 128 ? byte : byte - 256;
      state.r9d = dx >>> 0;
      state.cell = dx < 0 ? null : { dx, dy: null, x: null, y: null, index: null, value: null };
      state.sentinel = dx < 0;
      return state.sentinel
        ? "Байт FF расширяется со знаком до FFFFFFFF в R9D. Это маркер конца списка."
        : "Читаем dx = " + dx + " из памяти по адресу " + address("shapeTable", state.r11Offset) + ".";
    }],
    [404, "    test r9d, r9d", state => {
      resultFlags(state, state.r9d, false);
      return "TEST выставляет флаги по значению R9D. SF = " + state.flags.sf + ", ZF = " + state.flags.zf + ".";
    }],
    [405, "    js .fits", state => jumpIf(
      state, "sf", 1, 420,
      "SF = 1. Переходим к .fits, потому что дошли до маркера конца списка.",
      "SF = 0. Продолжаем проверку очередной клетки."
    )],
    [406, "    add r9d, ecx", state => {
      state.r9d = add32(state, state.r9d, state.ecx);
      state.cell.x = state.r9d | 0;
      return "Прибавляем x фигуры к её смещению dx. Получаем x = " + state.cell.x + ".";
    }],
    [407, "    cmp r9d, BOARD_WIDTH", state => {
      compare(state, state.r9d, boardWidth);
      return "Сравниваем x = " + state.cell.x + " с шириной 12. CF = " + state.flags.cf + ", ZF = " + state.flags.zf + ".";
    }],
    [408, "    jae .blocked           ; unsigned: отрицательные координаты тоже вне поля", state => jumpIf(
      state, "cf", 0, 423,
      "CF = 0. Беззнаковое x ≥ 12, поэтому переходим к .blocked. Координата y этой клетки ещё не вычислена.",
      "CF = 1. Координата x в пределах поля, можно прочитать dy."
    )],
    [409, "    movzx r10d, byte [r11 + 1]", state => {
      state.r10d = cornerBytes[state.r11Offset - cornerOffset + 1];
      state.cell.dy = state.r10d;
      return "Читаем dy = " + state.r10d + " из второго байта пары. MOVZX заполняет старшие биты R10D нулями.";
    }],
    [410, "    add r10d, edx", state => {
      state.r10d = add32(state, state.r10d, state.edx);
      state.cell.y = state.r10d | 0;
      return "Прибавляем y фигуры к dy. Теперь известна клетка (" + state.cell.x + ", " + state.cell.y + ").";
    }],
    [411, "    cmp r10d, BOARD_HEIGHT", state => {
      compare(state, state.r10d, boardHeight);
      return "Сравниваем y = " + state.cell.y + " с высотой 18. CF = " + state.flags.cf + ", ZF = " + state.flags.zf + ".";
    }],
    [412, "    jae .blocked", state => jumpIf(
      state, "cf", 0, 423,
      "CF = 0. Беззнаковое y ≥ 18, поэтому переходим к .blocked.",
      "CF = 1. Координата y в пределах поля. Можно вычислить индекс клетки."
    )],
    [413, "    imul r10d, BOARD_WIDTH", state => {
      const product = (state.r10d | 0) * boardWidth;
      state.r10d = product >>> 0;
      state.flags = { cf: Number(product !== (state.r10d | 0)), zf: null, sf: null };
      return "Умножаем y на 12. R10D = " + state.r10d + ", это начало ряда. После IMUL флаги ZF и SF не определены.";
    }],
    [414, "    add r10d, r9d", state => {
      state.r10d = add32(state, state.r10d, state.r9d);
      state.cell.index = state.r10d;
      return "Прибавляем x к началу ряда. R10D = " + state.r10d + ", это индекс клетки в board.";
    }],
    [415, "    lea rax, [board]", state => {
      state.rax = "board";
      return "В RAX попадает адрес board. В EAX видны младшие 32 бита того же адреса, а флаги сохраняются.";
    }],
    [416, "    cmp byte [rax + r10], 0", state => {
      const value = state.board[state.r10d];
      state.cell.value = value;
      compare(state, value, 0, true);
      return "Читаем board[" + state.r10d + "] = " + value + " и сравниваем байт с нулём. ZF = " + state.flags.zf + ".";
    }],
    [417, "    jne .blocked", state => jumpIf(
      state, "zf", 0, 423,
      "ZF = 0. В клетке уже есть закреплённый блок. Переходим к .blocked.",
      "ZF = 1. Клетка свободна, проверяем следующую пару координат."
    )],
    [418, "    add r11, 2", state => {
      addToShapePointer(state, 2);
      state.cell = null;
      return "Прибавляем два байта к R11. Указатель переходит к следующей паре.";
    }],
    [419, "    jmp .cell", state => {
      state.pc = 402;
      return "Безусловный переход к .cell. Следующей командой будет чтение dx.";
    }],
    [420, ".fits:"],
    [421, "    mov eax, 1", state => {
      state.rax = 1;
      return "Все клетки прошли проверку. Записываем результат 1 в EAX, обновляя и RAX.";
    }],
    [422, "    ret", state => {
      state.pc = null;
      return "Возврат в вызывающую процедуру с EAX = 1. Фигура помещается.";
    }],
    [423, ".blocked:"],
    [424, "    xor eax, eax", state => {
      state.rax = 0;
      resultFlags(state, 0, false);
      return "Записываем результат 0 в EAX. XOR выставляет CF = 0, ZF = 1 и SF = 0.";
    }],
    [425, "    ret", state => {
      state.pc = null;
      return "Возврат в вызывающую процедуру с EAX = 0. Кандидат отклонён.";
    }]
  ];

  const byLine = new Map(source.map(entry => [entry[0], entry]));

  function initialState(key) {
    const scenario = scenarios[key];
    const board = new Uint8Array(boardWidth * boardHeight);
    if (scenario.occupied) {
      const [x, y] = scenario.occupied;
      board[y * boardWidth + x] = 1;
    }
    return {
      pc: 398,
      lastLine: null,
      rax: null,
      ecx: scenario.x,
      edx: 0,
      r8d: cornerOrientation,
      r9d: null,
      r10d: null,
      r11Offset: null,
      flags: { cf: null, zf: null, sf: null },
      cell: null,
      sentinel: false,
      board,
      explanation: "ECX и EDX хранят позицию кандидата, R8D содержит индекс ориентации. Выполни первую команду."
    };
  }

  function execute(state) {
    const [, , instruction] = byLine.get(state.pc);
    const next = {
      ...state,
      pc: state.pc + 1,
      lastLine: state.pc,
      cell: state.cell && { ...state.cell }
    };
    next.explanation = instruction(next);
    if (next.pc !== null && !byLine.get(next.pc)[2]) next.pc++;
    return next;
  }

  function hex(value, width) {
    return "0x" + value.toString(16).toUpperCase().padStart(width, "0");
  }

  function register32(value) {
    if (value === null) return "—";
    return (value | 0) + " · " + hex(value, 8);
  }

  function registerRows(state) {
    return {
      ECX: register32(state.ecx),
      EDX: register32(state.edx),
      R8D: register32(state.r8d),
      EAX: state.rax === "board" ? "младшие 32 бита board" : register32(state.rax),
      RAX: typeof state.rax === "number" ? hex(state.rax, 16) : (state.rax ?? "—"),
      R9D: register32(state.r9d),
      R10D: register32(state.r10d),
      R11: state.r11Offset === null ? "—" : address("shapeTable", state.r11Offset)
    };
  }

  function inBoard(x, y) {
    return x >= 0 && y >= 0 && x < boardWidth && y < boardHeight;
  }

  function describeCell(state) {
    const cell = state.cell;
    if (!cell) return state.sentinel ? "Маркер конца списка клеток." : "Ожидаем чтения следующей пары.";
    if (cell.x === null) return "Прочитан dx = " + cell.dx + ". Координаты x и y ещё не вычислены.";
    if (cell.x < 0 || cell.x >= boardWidth) return "x = " + cell.x + " за пределами поля. Координата y ещё не вычислена.";
    if (cell.y === null) {
      const offset = cell.dy === null ? "" : ", прочитан dy = " + cell.dy;
      return "x = " + cell.x + offset + ". Координата y ещё не вычислена.";
    }
    let description = "Кандидат (" + cell.x + ", " + cell.y + ")";
    if (cell.index !== null) description += " · board[" + cell.index + "]";
    if (cell.value !== null) description += " = " + cell.value;
    return description + ".";
  }

  function prepareBoard(board) {
    const tiles = [];
    const fragment = document.createDocumentFragment();
    for (let y = 0; y < boardHeight; y++) {
      for (let x = 0; x < boardWidth; x++) {
        const tile = document.createElement("span");
        tile.className = "tile";
        tile.dataset.x = String(x);
        tile.dataset.y = String(y);
        tile.setAttribute("aria-hidden", "true");
        tiles.push(tile);
        fragment.append(tile);
      }
    }

    board.replaceChildren(fragment);
    return tiles;
  }

  function drawBoard(board, tiles, state) {
    const fixed = [];
    for (const [index, tile] of tiles.entries()) {
      tile.className = "tile";
      if (state.board[index]) {
        tile.classList.add("tile-fixed");
        fixed.push("(" + index % boardWidth + ", " + Math.floor(index / boardWidth) + ")");
      }
    }

    const candidates = [];
    for (const [dx, dy] of cornerCells) {
      const x = state.ecx + dx;
      const y = state.edx + dy;
      if (inBoard(x, y)) {
        tiles[y * boardWidth + x].classList.add("tile-candidate");
        candidates.push("(" + x + ", " + y + ")");
      }
    }

    const cell = state.cell;
    if (cell && cell.x !== null && cell.y !== null && inBoard(cell.x, cell.y)) {
      const tile = tiles[cell.y * boardWidth + cell.x];
      tile.classList.add("tile-checking");
      if (cell.value === 1) tile.classList.add("tile-collision");
    }

    const occupied = fixed.length ? " Закреплённые клетки " + fixed.join(", ") + "." : "";
    board.setAttribute("aria-label", "Поле 12 на 18. Кандидат уголка внутри поля " +
      candidates.join(", ") + "." + occupied + " " + describeCell(state));
  }

  function init() {
    const board = document.getElementById("cp-board");
    if (!board) return;
    const view = window.assemblyTraceView;
    const registers = document.getElementById("cp-registers");
    const flags = document.getElementById("cp-flags");
    const currentCell = document.getElementById("cp-cell");
    const tiles = prepareBoard(board);

    view.bind("cp", { source, initialState, execute }, (state, previous) => {
      view.renderValues(registers, registerRows(state), previous && registerRows(previous), "register");
      flags.textContent = "CF = " + (state.flags.cf ?? "?") +
        " · ZF = " + (state.flags.zf ?? "?") + " · SF = " + (state.flags.sf ?? "?");
      currentCell.textContent = describeCell(state);
      drawBoard(board, tiles, state);
    });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init, { once: true });
  } else {
    init();
  }
})();
