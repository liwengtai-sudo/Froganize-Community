const token = document.querySelector('meta[name="dropnest-token"]').content;

const elements = {
  healthPill: document.getElementById("health-pill"),
  healthLabel: document.getElementById("health-label"),
  desktopPath: document.getElementById("desktop-path"),
  timelinePath: document.getElementById("timeline-path"),
  configHealth: document.getElementById("config-health"),
  historyHealth: document.getElementById("history-health"),
  assess: document.getElementById("assess"),
  openDesktop: document.getElementById("open-desktop"),
  openTimeline: document.getElementById("open-timeline"),
  metrics: {
    recent: document.getElementById("metric-recent"),
    archive: document.getElementById("metric-archive"),
    unsafe: document.getElementById("metric-unsafe"),
  },
  assessmentTime: document.getElementById("assessment-time"),
  loadingState: document.getElementById("loading-state"),
  emptyState: document.getElementById("empty-state"),
  groups: document.getElementById("groups"),
  groupLists: {
    recent: document.getElementById("group-recent"),
    archive: document.getElementById("group-archive"),
    cleanup: document.getElementById("group-cleanup"),
    unsafe: document.getElementById("group-unsafe"),
  },
  cleanupCount: document.getElementById("cleanup-count"),
  selectionCount: document.getElementById("selection-count"),
  clearSelection: document.getElementById("clear-selection"),
  archiveSelected: document.getElementById("archive-selected"),
  trashSelected: document.getElementById("trash-selected"),
  undo: document.getElementById("undo"),
  activityPanel: document.getElementById("activity-panel"),
  activityTitle: document.getElementById("activity-title"),
  activityLines: document.getElementById("activity-lines"),
  problemPanel: document.getElementById("problem-panel"),
  problemList: document.getElementById("problem-list"),
  dialog: document.getElementById("confirm-dialog"),
  dialogTitle: document.getElementById("dialog-title"),
  dialogMessage: document.getElementById("dialog-message"),
  dialogList: document.getElementById("dialog-list"),
  dialogConfirm: document.getElementById("dialog-confirm"),
  toast: document.getElementById("toast"),
};

let currentAssessment = null;
let pendingConfirmation = null;
let toastTimer = null;

async function request(path, options = {}) {
  const method = options.method || "GET";
  const headers = { Accept: "application/json" };
  if (method !== "GET") {
    headers["Content-Type"] = "application/json";
    headers["X-DropNest-Token"] = token;
  }
  const response = await fetch(path, {
    method,
    headers,
    body: options.body ? JSON.stringify(options.body) : undefined,
  });
  let payload;
  try {
    payload = await response.json();
  } catch {
    throw new Error(`Unreadable local response (HTTP ${response.status}).`);
  }
  if (!response.ok || !payload.ok) {
    throw new Error(payload.error || `Operation failed (HTTP ${response.status}).`);
  }
  return payload;
}

function createElement(tag, className, text) {
  const node = document.createElement(tag);
  if (className) {
    node.className = className;
  }
  if (text !== undefined && text !== null) {
    node.textContent = text;
  }
  return node;
}

function setBusy(button, busy, busyLabel) {
  if (!button.dataset.originalLabel) {
    button.dataset.originalLabel = button.textContent.trim();
  }
  button.disabled = busy;
  button.textContent = busy ? busyLabel : button.dataset.originalLabel;
}

function showToast(message, error = false) {
  clearTimeout(toastTimer);
  elements.toast.textContent = message;
  elements.toast.classList.toggle("error", error);
  elements.toast.classList.add("visible");
  toastTimer = window.setTimeout(() => {
    elements.toast.classList.remove("visible");
  }, 3600);
}

function renderProblems(problems) {
  elements.problemList.replaceChildren();
  elements.problemPanel.hidden = problems.length === 0;
  for (const problem of problems) {
    elements.problemList.append(createElement("li", "", problem));
  }
}

function renderStatus(status) {
  elements.desktopPath.textContent = status.desktop;
  elements.timelinePath.textContent = `${status.workspace}/Timeline`;
  elements.configHealth.textContent = status.config_valid ? "OK" : "Error";
  elements.historyHealth.textContent = status.history_valid ? "OK" : "Error";
  elements.healthPill.dataset.state = status.valid ? "healthy" : "error";
  elements.healthLabel.textContent = status.valid ? "Local service ready" : "Workspace needs attention";
  elements.assess.disabled = !status.valid;
  elements.undo.disabled = !status.valid || !status.latest_batch_id;
  renderProblems(status.problems);
}

async function refreshStatus() {
  try {
    const payload = await request("/api/status");
    renderStatus(payload.status);
  } catch (error) {
    elements.healthPill.dataset.state = "error";
    elements.healthLabel.textContent = "Local service unavailable";
    showToast(error.message, true);
  }
}

function ageLabel(entry) {
  if (entry.age_days === null || entry.age_days === undefined) {
    return "Unknown modification time";
  }
  if (entry.age_days === 0) {
    return "Modified today";
  }
  return `Modified ${entry.age_days} days ago`;
}

function typeLabel(entry) {
  if (entry.item_type === "directory") {
    return "Whole folder";
  }
  if (entry.item_type === "file") {
    return "File";
  }
  return "Unavailable";
}

function cleanupReasonLabel(entry) {
  const labels = {
    cleanup_system_junk: "Regenerable macOS desktop metadata",
    cleanup_temporary: "Temporary filename or extension",
    cleanup_partial_download: "Incomplete download",
  };
  return labels[entry.reason_code] || "Recognized temporary item";
}

function shortTarget(target) {
  if (!target) {
    return "";
  }
  const marker = "/Timeline/";
  const index = target.indexOf(marker);
  return index >= 0 ? `Timeline/${target.slice(index + marker.length)}` : target;
}

function selectedCheckboxes(group = null, action = null) {
  let selector = "input.item-checkbox";
  if (group) {
    selector += `[data-group="${group}"]`;
  }
  if (action) {
    selector += `[data-action="${action}"]`;
  }
  selector += ":checked";
  return Array.from(document.querySelectorAll(selector));
}

function selectableCheckboxes(group = null, action = null) {
  let selector = "input.item-checkbox";
  if (group) {
    selector += `[data-group="${group}"]`;
  }
  if (action) {
    selector += `[data-action="${action}"]`;
  }
  selector += ":not(:disabled)";
  return Array.from(document.querySelectorAll(selector));
}

function selectedNames(action) {
  return selectedCheckboxes(null, action).map(
    (checkbox) => checkbox.dataset.name,
  );
}

function updateSelection() {
  const archiveCount = selectedCheckboxes(null, "archive").length;
  const trashCount = selectedCheckboxes(null, "trash").length;
  elements.selectionCount.textContent = archiveCount;
  elements.archiveSelected.disabled = !currentAssessment || archiveCount === 0;
  elements.trashSelected.disabled = !currentAssessment || trashCount === 0;
  elements.clearSelection.disabled = archiveCount === 0;

  for (const button of document.querySelectorAll(".group-select")) {
    const group = button.dataset.group;
    const choices = selectableCheckboxes(group);
    const selected = selectedCheckboxes(group);
    button.disabled = choices.length === 0;
    button.textContent =
      choices.length > 0 && selected.length === choices.length
        ? "Deselect group"
        : "Select group";
  }
}

async function revealItem(name, button) {
  if (!currentAssessment) {
    return;
  }
  setBusy(button, true, "Locating…");
  try {
    await request("/api/reveal", {
      method: "POST",
      body: {
        assessment_id: currentAssessment.assessment_id,
        name,
      },
    });
    showToast(`Revealed ${name} in Finder.`);
  } catch (error) {
    showToast(error.message, true);
  } finally {
    setBusy(button, false, "");
  }
}

function renderEntry(entry, index) {
  const row = createElement(
    "article",
    `item-row${entry.selectable ? "" : " disabled"}`,
  );
  const checkbox = document.createElement("input");
  checkbox.type = "checkbox";
  checkbox.className = "item-checkbox";
  checkbox.id = `desktop-item-${index}`;
  checkbox.dataset.name = entry.name;
  checkbox.dataset.group = entry.group;
  checkbox.dataset.action = entry.action || "";
  checkbox.checked = entry.default_selected && entry.selectable;
  checkbox.disabled = !entry.selectable;
  checkbox.addEventListener("change", updateSelection);

  const label = document.createElement("label");
  label.className = "item-check";
  label.htmlFor = checkbox.id;
  label.append(checkbox, createElement("span", "check-visual"));

  const icon = createElement(
    "span",
    `item-icon ${entry.item_type || "unknown"}`,
    entry.item_type === "directory" ? "▰" : "▤",
  );
  icon.setAttribute("aria-hidden", "true");

  const main = createElement("div", "item-main");
  const titleLine = createElement("div", "item-title-line");
  titleLine.append(
    createElement("strong", "item-name", entry.name),
    createElement("span", "item-type", typeLabel(entry)),
  );
  main.append(titleLine);

  if (entry.action === "trash") {
    const exactTime = new Date(entry.classification_time).toLocaleString("en-US");
    main.append(
      createElement(
        "span",
        "item-meta",
        `${ageLabel(entry)} · Modified ${exactTime}`,
      ),
      createElement(
        "span",
        "item-cleanup-reason",
        `Reason: ${cleanupReasonLabel(entry)}`,
      ),
      createElement(
        "span",
        "item-target cleanup-target",
        "Recoverable from Finder Trash",
      ),
    );
  } else if (entry.selectable) {
    const exactTime = new Date(entry.classification_time).toLocaleString("en-US");
    const rename = entry.renamed_from ? " · Renamed to avoid a conflict" : "";
    const meta = createElement(
      "span",
      "item-meta",
      `${ageLabel(entry)} · Modified ${exactTime}${rename}`,
    );
    const target = createElement(
      "span",
      "item-target",
      `Archive in ${shortTarget(entry.target)}`,
    );
    main.append(meta, target);
  } else {
    main.append(
      createElement(
        "span",
        "item-reason",
        entry.reason || "Cannot safely assess this item.",
      ),
    );
  }

  const reveal = createElement("button", "reveal-button", "Reveal in Finder");
  reveal.type = "button";
  reveal.addEventListener("click", () => revealItem(entry.name, reveal));

  row.append(label, icon, main, reveal);
  return row;
}

function renderGroupEmpty(group) {
  const labels = {
    recent: "No recently modified items.",
    archive: "No items older than a week.",
    cleanup: "No temporary items found.",
    unsafe: "No skipped items.",
  };
  return createElement("p", "group-empty", labels[group]);
}

function renderAssessment(assessment) {
  currentAssessment = assessment;
  elements.loadingState.hidden = true;
  elements.assessmentTime.textContent = `Reviewed ${new Date(
    assessment.generated_at,
  ).toLocaleString("en-US")}`;
  elements.desktopPath.textContent = assessment.desktop;
  elements.timelinePath.textContent = assessment.archive;

  for (const [group, metric] of Object.entries(elements.metrics)) {
    metric.textContent = assessment.summary[group];
  }
  elements.cleanupCount.textContent = assessment.summary.cleanup;
  for (const list of Object.values(elements.groupLists)) {
    list.replaceChildren();
  }

  if (assessment.entries.length === 0) {
    elements.emptyState.hidden = false;
    elements.groups.hidden = true;
    updateSelection();
    return;
  }

  elements.emptyState.hidden = true;
  elements.groups.hidden = false;
  assessment.entries.forEach((entry, index) => {
    const list = elements.groupLists[entry.group] || elements.groupLists.recent;
    list.append(renderEntry(entry, index));
  });
  for (const [group, list] of Object.entries(elements.groupLists)) {
    if (!list.children.length) {
      list.append(renderGroupEmpty(group));
    }
  }
  updateSelection();
}

async function assessDesktop(options = {}) {
  setBusy(elements.assess, true, "Reviewing…");
  elements.loadingState.hidden = false;
  elements.emptyState.hidden = true;
  elements.groups.hidden = true;
  elements.archiveSelected.disabled = true;
  elements.trashSelected.disabled = true;
  try {
    const payload = await request("/api/assess", { method: "POST" });
    renderAssessment(payload.assessment);
    if (!options.silent) {
      showToast(
        `Review complete: ${payload.assessment.summary.archive} suggested items.`,
      );
    }
  } catch (error) {
    currentAssessment = null;
    elements.loadingState.hidden = true;
    elements.assessmentTime.textContent = "Review failed";
    renderActivity("Desktop review failed", [error.message], true);
    showToast(error.message, true);
  } finally {
    setBusy(elements.assess, false, "");
  }
}

function renderActivity(title, lines, error = false) {
  elements.activityTitle.textContent = title;
  elements.activityLines.replaceChildren();
  elements.activityPanel.classList.toggle("error", error);
  for (const line of lines) {
    elements.activityLines.append(createElement("p", "", line));
  }
  elements.activityPanel.hidden = false;
}

function askConfirmation(
  title,
  message,
  items,
  action,
  confirmLabel,
  confirmTone = "primary",
) {
  pendingConfirmation = action;
  elements.dialogTitle.textContent = title;
  elements.dialogMessage.textContent = message;
  elements.dialogConfirm.textContent = confirmLabel;
  elements.dialogConfirm.classList.toggle(
    "button-primary",
    confirmTone !== "trash",
  );
  elements.dialogConfirm.classList.toggle(
    "button-trash",
    confirmTone === "trash",
  );
  elements.dialogList.replaceChildren();
  const shown = items.slice(0, 8);
  for (const item of shown) {
    elements.dialogList.append(createElement("span", "", item));
  }
  if (items.length > shown.length) {
    elements.dialogList.append(
      createElement("span", "more", `and ${items.length - shown.length} more`),
    );
  }
  elements.dialog.showModal();
}

async function archiveSelection() {
  if (!currentAssessment) {
    return;
  }
  const names = selectedNames("archive");
  setBusy(elements.archiveSelected, true, "Archiving…");
  try {
    const payload = await request("/api/archive", {
      method: "POST",
      body: {
        assessment_id: currentAssessment.assessment_id,
        selected: names,
      },
    });
    const summary = payload.batch.summary;
    renderActivity(
      "Desktop organized",
      [
        `Moved ${summary.moved}; failed ${summary.failed}.`,
        `Batch: ${payload.batch.batch_id || "none"}`,
      ],
      summary.failed > 0,
    );
    currentAssessment = null;
    showToast(
      `Archived ${summary.moved} items.`,
      summary.failed > 0,
    );
    await Promise.all([refreshStatus(), assessDesktop({ silent: true })]);
  } catch (error) {
    currentAssessment = null;
    renderActivity("Archive failed", [error.message], true);
    showToast(error.message, true);
    await assessDesktop({ silent: true });
  } finally {
    setBusy(elements.archiveSelected, false, "");
  }
}

async function trashSelection() {
  if (!currentAssessment) {
    return;
  }
  const names = selectedNames("trash");
  setBusy(elements.trashSelected, true, "Moving to Trash…");
  try {
    const payload = await request("/api/trash", {
      method: "POST",
      body: {
        assessment_id: currentAssessment.assessment_id,
        selected: names,
      },
    });
    const summary = payload.batch.summary;
    renderActivity(
      "Cleanup complete",
      [
        `Trashed ${summary.trashed}; failed ${summary.failed}.`,
        "These items can be restored from Finder Trash.",
      ],
      summary.failed > 0,
    );
    currentAssessment = null;
    showToast(
      `Moved ${summary.trashed} items to Trash.`,
      summary.failed > 0,
    );
    await Promise.all([refreshStatus(), assessDesktop({ silent: true })]);
  } catch (error) {
    currentAssessment = null;
    renderActivity("Cleanup failed", [error.message], true);
    showToast(error.message, true);
    await assessDesktop({ silent: true });
  } finally {
    setBusy(elements.trashSelected, false, "");
  }
}

async function executeUndo() {
  setBusy(elements.undo, true, "Undoing…");
  try {
    const payload = await request("/api/undo", { method: "POST" });
    const summary = payload.batch.summary;
    if (!payload.batch.batch_id) {
      renderActivity("Nothing to undo", ["No items left to restore from the last batch."]);
      showToast("Nothing to restore.");
    } else {
      renderActivity(
        "Undo complete",
        [
          `Restored ${summary.restored}; failed ${summary.failed}.`,
          `Undo batch: ${payload.batch.batch_id}`,
        ],
        summary.failed > 0,
      );
      showToast(
        `Restored ${summary.restored} items.`,
        summary.failed > 0,
      );
    }
    currentAssessment = null;
    await Promise.all([refreshStatus(), assessDesktop({ silent: true })]);
  } catch (error) {
    renderActivity("Undo failed", [error.message], true);
    showToast(error.message, true);
  } finally {
    setBusy(elements.undo, false, "");
  }
}

async function openFolder(target, button) {
  setBusy(button, true, "Opening…");
  try {
    await request("/api/open", {
      method: "POST",
      body: { target },
    });
    showToast(target === "desktop" ? "Opened Desktop." : "Opened Timeline.");
  } catch (error) {
    showToast(error.message, true);
  } finally {
    setBusy(button, false, "");
  }
}

elements.assess.addEventListener("click", () => assessDesktop());
elements.openDesktop.addEventListener("click", () => {
  openFolder("desktop", elements.openDesktop);
});
elements.openTimeline.addEventListener("click", () => {
  openFolder("timeline", elements.openTimeline);
});

for (const button of document.querySelectorAll(".group-select")) {
  button.addEventListener("click", () => {
    const choices = selectableCheckboxes(button.dataset.group);
    const allSelected =
      choices.length > 0 && selectedCheckboxes(button.dataset.group).length === choices.length;
    for (const checkbox of choices) {
      checkbox.checked = !allSelected;
    }
    updateSelection();
  });
}

elements.clearSelection.addEventListener("click", () => {
  for (const checkbox of selectableCheckboxes(null, "archive")) {
    checkbox.checked = false;
  }
  updateSelection();
});

elements.archiveSelected.addEventListener("click", () => {
  const names = selectedNames("archive");
  askConfirmation(
    `Archive ${names.length} items?`,
    "Only the selected top-level items will move. Folders stay intact and existing names are never overwritten.",
    names,
    archiveSelection,
    "Confirm archive",
  );
});

elements.trashSelected.addEventListener("click", () => {
  const names = selectedNames("trash");
  askConfirmation(
    `Move ${names.length} items to Trash?`,
    "Only the selected temporary items will move. Restore them from Finder Trash if needed.",
    names,
    trashSelection,
    "Move to Trash",
    "trash",
  );
});

elements.undo.addEventListener("click", () => {
  askConfirmation(
    "Undo the latest batch?",
    "Restore outstanding items to Desktop without overwriting existing files.",
    [],
    executeUndo,
    "Confirm undo",
  );
});

elements.dialogConfirm.addEventListener("click", (event) => {
  event.preventDefault();
  elements.dialog.close("confirm");
  if (pendingConfirmation) {
    const action = pendingConfirmation;
    pendingConfirmation = null;
    action();
  }
});

elements.dialog.addEventListener("close", () => {
  if (elements.dialog.returnValue !== "confirm") {
    pendingConfirmation = null;
  }
});

Promise.all([refreshStatus(), assessDesktop({ silent: true })]);
