(function () {
  "use strict";

  function prepareCode(code, source) {
    const lines = new Map();
    for (const [key, text, instruction, line = key] of source) {
      const item = document.createElement("li");
      item.className = instruction ? "trace-line" : "trace-line trace-label";
      item.dataset.line = String(line);
      const number = document.createElement("span");
      number.className = "trace-line-no";
      number.textContent = String(line);
      number.setAttribute("aria-hidden", "true");
      const instructionText = document.createElement("code");
      instructionText.textContent = text;
      item.append(number, instructionText);
      code.append(item);
      lines.set(key, item);
    }
    return lines;
  }

  function renderCode(code, lines, state) {
    for (const [key, item] of lines) {
      const isNext = state.pc === key;
      item.classList.toggle("is-next", isNext);
      item.classList.toggle("is-executed", state.lastLine === key);
      if (isNext) item.setAttribute("aria-current", "step");
      else item.removeAttribute("aria-current");
    }
    const last = lines.get(state.lastLine);
    const next = lines.get(state.pc);
    if ((!last && !next) || code.clientHeight === 0) return;
    const top = code.getBoundingClientRect().top + code.clientTop;
    const bottom = top + code.clientHeight;
    const currentBounds = (next ?? last).getBoundingClientRect();
    const lastBounds = (last ?? next).getBoundingClientRect();
    const rangeTop = Math.min(currentBounds.top, lastBounds.top);
    const rangeBottom = Math.max(currentBounds.bottom, lastBounds.bottom);
    const showBoth = rangeBottom - rangeTop <= code.clientHeight;
    const showTop = showBoth ? rangeTop : currentBounds.top;
    const showBottom = showBoth ? rangeBottom : currentBounds.bottom;
    if (showTop < top) code.scrollTop += showTop - top;
    else if (showBottom > bottom) code.scrollTop += showBottom - bottom;
  }

  function renderValues(body, values, previous, kind) {
    const rows = document.createDocumentFragment();
    for (const [name, value] of Object.entries(values)) {
      const row = document.createElement("tr");
      row.dataset[kind] = name;
      row.classList.toggle("is-changed", Boolean(previous && previous[name] !== value));
      const heading = document.createElement("th");
      heading.scope = "row";
      heading.textContent = name;
      const cell = document.createElement("td");
      cell.textContent = value;
      row.append(heading, cell);
      rows.append(row);
    }
    body.replaceChildren(rows);
  }

  function bind(prefix, model, renderState) {
    const get = name => document.getElementById(prefix + "-" + name);
    const scenario = get("scenario");
    if (!scenario) return;
    const code = get("code");
    const step = get("step");
    const back = get("back");
    const lines = prepareCode(code, model.source);
    const count = get("count");
    const explanation = get("explanation");
    let history = [];

    function render() {
      const index = history.length - 1;
      const state = history[index];
      const previous = index > 0 ? history[index - 1] : null;
      renderCode(code, lines, state);
      count.textContent = "Выполнено инструкций — " + index;
      const sourceLine = lines.get(state.lastLine)?.dataset.line;
      explanation.textContent = sourceLine
        ? "Строка " + sourceLine + ". " + state.explanation
        : state.explanation;
      renderState(state, previous);
      step.disabled = state.pc === null;
      back.disabled = index === 0;
    }

    function restart() {
      history = [model.initialState(scenario.value)];
      render();
    }

    step.addEventListener("click", () => {
      const state = history.at(-1);
      if (state.pc === null) return;
      history.push(model.execute(state));
      render();
    });
    back.addEventListener("click", () => {
      if (history.length < 2) return;
      history.pop();
      render();
    });
    get("reset").addEventListener("click", restart);
    scenario.addEventListener("change", restart);
    restart();
  }

  window.assemblyTraceView = { bind, renderValues };
})();
