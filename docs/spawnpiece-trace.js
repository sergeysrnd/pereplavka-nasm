(function () {
  "use strict";

  const shapes = [
    { name: "Домино", cells: [[0, 0], [1, 0]] },
    { name: "Уголок", cells: [[0, 0], [0, 1], [1, 1]] },
    { name: "Полоска", cells: [[0, 0], [1, 0], [2, 0]] },
    { name: "П-образная", cells: [[0, 0], [1, 0], [2, 0], [0, 1], [2, 1]] },
    { name: "Крест", cells: [[1, 0], [0, 1], [1, 1], [2, 1], [1, 2]] }
  ];

  function prepareTiles(board, width, height) {
    const tiles = Array.from({ length: width * height }, (_, index) => {
      const tile = document.createElement("span");
      tile.dataset.x = String(index % width);
      tile.dataset.y = String(Math.floor(index / width));
      tile.setAttribute("aria-hidden", "true");
      return tile;
    });
    board.append(...tiles);
    return tiles;
  }

  function clearTiles(tiles) {
    for (const tile of tiles) tile.className = "tile";
  }

  function paintCells(tiles, width, cells, style) {
    for (const [x, y] of cells) tiles[y * width + x].classList.add(style);
  }

  function drawShape(tiles, label, shape) {
    clearTiles(tiles);
    label.textContent = shape?.name ?? "—";
    if (shape) paintCells(tiles, 3, shape.cells, "tile-active");
  }

  function drawField(tiles, state) {
    clearTiles(tiles);
    paintCells(tiles, 12, state.occupiedCells, "tile-fixed");
    const isTesting = state.pc === "try-prologue" || state.pc === 676 || state.canPlaceResult !== null;
    if (isTesting) {
      paintCells(tiles, 12, state.candidateCells, state.committed ? "tile-active" : "tile-candidate");
    }
    if (state.blockingCell) paintCells(tiles, 12, [state.blockingCell], "tile-collision");
  }

  function describeField(state) {
    if (state.committed) {
      return `Уголок на поле. Начало фигуры — (${state.memory.activeX}, ${state.memory.activeY}).`;
    }
    if (state.blockingCell) {
      const [x, y] = state.blockingCell;
      return `Клетка (${x}, ${y}) занята. canPlace вернул EAX = 0.`;
    }
    if (state.canPlaceResult === 1) return "Все три клетки свободны. canPlace вернул EAX = 1.";
    if (state.pc === "try-prologue" || state.pc === 676) return "Кандидат на позицию (5, 0) ждёт проверки.";
    return "Кандидат ещё не проверен.";
  }

  function init() {
    const get = name => document.getElementById("sp-" + name);
    const board = get("board");
    if (!board) return;
    const model = window.spawnPieceTraceModel;
    const view = window.assemblyTraceView;
    const field = prepareTiles(board, 12, 4);
    const preview = prepareTiles(get("preview"), 3, 3);
    const active = prepareTiles(get("active"), 3, 3);
    const previewName = get("preview-name");
    const activeName = get("active-name");
    const registers = get("registers");
    const memory = get("memory");
    const flags = get("flags");
    const cell = get("cell");

    view.bind("sp", model, (state, previous) => {
      view.renderValues(registers, model.registerRows(state), previous && model.registerRows(previous), "register");
      view.renderValues(memory, model.memoryRows(state), previous && model.memoryRows(previous), "variable");
      flags.textContent = "ZF = " + (state.flags.zf ?? "?");
      drawShape(preview, previewName, shapes[state.memory.nextShape]);
      drawShape(active, activeName, state.committed ? shapes[state.memory.activeShape >> 2] : null);
      drawField(field, state);
      cell.textContent = describeField(state);
      board.setAttribute("aria-label", "Верхние четыре ряда поля. " + cell.textContent);
    });
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init, { once: true });
  } else {
    init();
  }
})();
