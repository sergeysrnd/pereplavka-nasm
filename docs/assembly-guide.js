(() => {
  "use strict";

  const boardWidth = 12;
  const boardHeight = 18;
  const topCorner = [[5, 0], [5, 1], [6, 1]];
  const fallenCorner = [[5, 16], [5, 17], [6, 17]];

  const tourSteps = [
    {
      title: "Подготовка новой партии",
      summary: "resetGame очищает board. Из пятёрки [1, 0, 4, 2, 3] drawNextShape достаёт первый тип, уголок, и записывает его в nextShape.",
      code: [
        "call drawNextShape",
        "mov [nextShape], eax",
        "call spawnPiece"
      ],
      active: "Пока нет",
      preview: "Уголок (тип 1)",
      result: "Поле пусто, nextShape = 1.",
      marks: {},
      description: "Поле 12 на 18 пустое. Активная фигура появится после spawnPiece. Следующая фигура — уголок."
    },
    {
      title: "Появление уголка",
      summary: "spawnPiece берёт тип 1 из nextShape. Команда shl умножает его на четыре и выбирает ориентацию 0. Уголок помещается в точке (5, 0).",
      code: [
        "mov r8d, [nextShape]",
        "shl r8d, 2",
        "mov ecx, SPAWN_X",
        "xor edx, edx",
        "call tryPlace"
      ],
      active: "Уголок · (5, 0) · activeShape = 4",
      preview: "Домино (тип 0)",
      result: "Уголок размещён. В предпросмотр попадает домино.",
      marks: { "tile-active": topCorner },
      description: "Поле 12 на 18. Активный уголок занимает клетки (5, 0), (5, 1) и (6, 1). Закреплённых клеток нет. Следующая фигура — домино."
    },
    {
      title: "Последняя допустимая позиция",
      summary: "Пробел вызывает dropPiece. Цикл проверяет y + 1 и доходит до y = 16. Здесь показано состояние внутри одного вызова. Экран игры обновится по завершении сброса.",
      code: [
        "mov ecx, [activeX]",
        "mov edx, [activeY]",
        "inc edx",
        "mov r8d, [activeShape]",
        "call tryPlace",
        "test eax, eax",
        "jnz .fall"
      ],
      active: "Уголок · (5, 16) · activeShape = 4",
      preview: "Домино (тип 0)",
      result: "tryPlace вернула 1 для y = 16.",
      marks: { "tile-active": fallenCorner },
      description: "Поле 12 на 18. Активный уголок у дна занимает клетки (5, 16), (5, 17) и (6, 17). Закреплённых клеток нет."
    },
    {
      title: "Проверка выхода за нижнюю границу",
      summary: "Попытка с y = 17 даёт клетки (5, 17), (5, 18) и (6, 18). Ряды поля заканчиваются на y = 17. Подсветка отмечает клетку попытки, которая лежит внутри поля.",
      code: [
        "add r10d, edx",
        "cmp r10d, BOARD_HEIGHT",
        "jae .blocked",
        "",
        ".blocked:",
        "    xor eax, eax",
        "    ret"
      ],
      active: "Уголок · (5, 16) · activeShape = 4",
      preview: "Домино (тип 0)",
      result: "canPlace возвращает 0, поэтому tryPlace сохраняет y = 16.",
      marks: {
        "tile-active": fallenCorner,
        "tile-collision": [[5, 17]]
      },
      description: "Поле 12 на 18. Уголок сохраняет клетки (5, 16), (5, 17) и (6, 17). При попытке перейти на y = 17 подсвечена клетка (5, 17), а две клетки с y = 18 выходят за нижнюю границу."
    },
    {
      title: "Закрепление и появление домино",
      summary: "lockPiece записывает три клетки уголка в board. clearRows возвращает ноль. spawnPiece переносит домино из предпросмотра на поле и подставляет крест в nextShape.",
      code: [
        "lea rcx, [board]",
        "mov edx, 1",
        "call paintPiece",
        "call clearRows",
        "imul edx, eax, POINTS_PER_ROW"
      ],
      active: "Домино · (5, 0) · activeShape = 0",
      preview: "Крест (тип 4)",
      result: "В board[197], board[209] и board[210] записаны единицы. Счёт остаётся 0.",
      marks: {
        "tile-fixed": fallenCorner,
        "tile-active": [[5, 0], [6, 0]]
      },
      description: "Поле 12 на 18. Внизу закреплены клетки уголка (5, 16), (5, 17) и (6, 17). Активное домино занимает (5, 0) и (6, 0). Следующая фигура — крест."
    }
  ];

  const fullRows = [];
  for (const y of [16, 17]) {
    for (let x = 0; x < boardWidth; x++) {
      fullRows.push([x, y]);
    }
  }

  const rowsStages = {
    before: {
      title: "Два полных ряда после закрепления",
      summary: "Вертикальное домино заняло x = 0 в строках y = 16 и y = 17. В этих строках больше нет пустых клеток. Две одиночные клетки выше показывают, как сдвинутся строки.",
      result: "К удалению отмечены исходные y = 16 и y = 17.",
      marks: {
        "tile-fixed": [[7, 14], [4, 15]],
        "tile-cleared": fullRows
      },
      description: "Нижние пять строк поля, y от 13 до 17. Заполнены строки 16 и 17. Выше закреплены клетки (7, 14) и (4, 15)."
    },
    after: {
      title: "Ряды выше сдвинулись вниз",
      summary: "clearRows пропускает полные строки при чтении. Затем копирует исходный ряд 15 в ряд 17, а исходный ряд 14 в ряд 16. Так сохраняются столбцы обеих клеток.",
      result: "Очищено 2 ряда. Начислено 200 очков.",
      marks: { "tile-fixed": [[7, 16], [4, 17]] },
      description: "Нижние пять строк поля, y от 13 до 17. После удаления двух рядов остались клетки (7, 16) и (4, 17). Обе сместились на две строки вниз."
    }
  };

  function drawBoard(board, firstRow, height, marks, description) {
    const fragment = document.createDocumentFragment();
    const tiles = [];
    for (let index = 0; index < boardWidth * height; index++) {
      const tile = document.createElement("span");
      tile.className = "tile";
      tile.setAttribute("aria-hidden", "true");
      tiles.push(tile);
      fragment.append(tile);
    }

    for (const [className, cells] of Object.entries(marks)) {
      for (const [x, y] of cells) {
        const row = y - firstRow;
        if (x >= 0 && x < boardWidth && row >= 0 && row < height) {
          tiles[row * boardWidth + x].classList.add(className);
        }
      }
    }

    board.replaceChildren(fragment);
    board.setAttribute("aria-label", description);
  }

  function initTour() {
    const board = document.getElementById("tour-board");
    if (!board) return;

    const counter = document.getElementById("tour-counter");
    const title = document.getElementById("tour-title");
    const summary = document.getElementById("tour-summary");
    const code = document.getElementById("tour-code");
    const active = document.getElementById("tour-active");
    const preview = document.getElementById("tour-preview");
    const result = document.getElementById("tour-result");
    const previous = document.getElementById("tour-prev");
    const next = document.getElementById("tour-next");
    const buttons = document.querySelectorAll("[data-tour-step]");
    const lastIndex = tourSteps.length - 1;
    let currentIndex = 0;

    function showStep(index) {
      currentIndex = Math.max(0, Math.min(lastIndex, index));
      const step = tourSteps[currentIndex];
      counter.textContent = "Шаг " + (currentIndex + 1) + " из " + tourSteps.length;
      title.textContent = step.title;
      summary.textContent = step.summary;
      code.textContent = step.code.join("\n");
      active.textContent = step.active;
      preview.textContent = step.preview;
      result.textContent = step.result;
      drawBoard(board, 0, boardHeight, step.marks, step.description);

      previous.disabled = currentIndex === 0;
      next.disabled = currentIndex === lastIndex;
      for (const button of buttons) {
        const selected = Number(button.dataset.tourStep) === currentIndex;
        button.setAttribute("aria-pressed", String(selected));
      }
    }

    for (const button of buttons) {
      button.addEventListener("click", () => showStep(Number(button.dataset.tourStep)));
    }
    previous.addEventListener("click", () => showStep(currentIndex - 1));
    next.addEventListener("click", () => showStep(currentIndex + 1));
    showStep(0);
  }

  function initRows() {
    const board = document.getElementById("rows-board");
    if (!board) return;

    const title = document.getElementById("rows-title");
    const summary = document.getElementById("rows-summary");
    const result = document.getElementById("rows-result");
    const buttons = document.querySelectorAll("[data-rows-stage]");

    function showStage(stageName) {
      const stage = rowsStages[stageName];
      title.textContent = stage.title;
      summary.textContent = stage.summary;
      result.textContent = stage.result;
      drawBoard(board, 13, 5, stage.marks, stage.description);
      for (const button of buttons) {
        button.setAttribute("aria-pressed", String(button.dataset.rowsStage === stageName));
      }
    }

    for (const button of buttons) {
      button.addEventListener("click", () => showStage(button.dataset.rowsStage));
    }
    showStage("before");
  }

  function linkRepositoryFiles() {
    if (window.location.hostname !== "sergeysrnd.github.io") return;
    const githubFiles = "https://github.com/sergeysrnd/pereplavka-nasm/blob/main/";
    for (const link of document.querySelectorAll("a[data-repository-path]")) {
      link.href = new URL(link.dataset.repositoryPath, githubFiles).href;
    }
  }

  function init() {
    linkRepositoryFiles();
    initTour();
    initRows();
  }

  if (document.readyState === "loading") {
    document.addEventListener("DOMContentLoaded", init, { once: true });
  } else {
    init();
  }
})();
