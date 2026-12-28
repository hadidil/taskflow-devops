const form = document.querySelector("#task-form");
const title = document.querySelector("#title");
const save = document.querySelector("#save");
const cancel = document.querySelector("#cancel");
const list = document.querySelector("#tasks");
const status = document.querySelector("#status");
let editingId = null;
let busy = false;

async function api(path = "", method = "GET", data) {
  const options = { method };
  if (data !== undefined) {
    options.headers = { "Content-Type": "application/json" };
    options.body = JSON.stringify(data);
  }
  const response = await fetch("/api/tasks" + path, options);
  if (!response.ok) {
    throw new Error(response.status === 422
      ? "Le titre doit contenir entre 1 et 120 caractères."
      : "Impossible de traiter la demande. Réessayez.");
  }
  if (response.status !== 204) return response.json();
}

function resetForm() {
  editingId = null;
  form.reset();
  document.querySelector('label[for="title"]').textContent = "Nouvelle tâche";
  save.textContent = "Ajouter";
  cancel.hidden = true;
}

function beginEdit(task) {
  editingId = task.id;
  title.value = task.title;
  document.querySelector('label[for="title"]').textContent = "Modifier la tâche";
  save.textContent = "Enregistrer";
  cancel.hidden = false;
  title.focus();
}

function render(tasks) {
  list.replaceChildren();
  for (const task of tasks) {
    const item = document.createElement("li");
    item.classList.toggle("completed", task.completed);
    item.dataset.id = task.id;
    item.append(document.querySelector("#task-template").content.cloneNode(true));

    const checkbox = item.querySelector("input");
    checkbox.checked = task.completed;
    item.querySelector("span").textContent = task.title;
    checkbox.addEventListener("change", async () => {
      const completed = checkbox.checked;
      checkbox.checked = task.completed;
      await run(async () => {
        const updated = await api("/" + task.id, "PUT", { title: task.title, completed });
        tasks[tasks.indexOf(task)] = updated;
        render(tasks);
      });
      list.querySelector('[data-id="' + task.id + '"] input')?.focus();
    });
    item.querySelector(".edit").addEventListener("click", () => beginEdit(task));
    item.querySelector(".delete").addEventListener("click", () => run(async () => {
      await api("/" + task.id, "DELETE");
      if (editingId === task.id) resetForm();
      tasks.splice(tasks.indexOf(task), 1);
      render(tasks);
      title.focus();
    }));
    list.append(item);
  }
  status.textContent = tasks.length ? "" : "Aucune tâche pour le moment.";
}

async function run(action) {
  if (busy) return;
  busy = true;
  save.disabled = true;
  cancel.disabled = true;
  list.inert = true;
  status.textContent = "";
  try {
    await action();
  } catch (error) {
    status.textContent = error instanceof TypeError
      ? "Connexion impossible. Réessayez."
      : error.message;
  } finally {
    busy = false;
    save.disabled = false;
    cancel.disabled = false;
    list.inert = false;
  }
}

let tasks = [];
form.addEventListener("submit", event => {
  event.preventDefault();
  const newTitle = title.value.trim();
  if (!newTitle) {
    status.textContent = "Saisissez un titre.";
    title.focus();
    return;
  }
  run(async () => {
    if (editingId === null) {
      tasks.push(await api("", "POST", { title: newTitle }));
    } else {
      const index = tasks.findIndex(task => task.id === editingId);
      tasks[index] = await api("/" + editingId, "PUT", {
        title: newTitle,
        completed: tasks[index].completed,
      });
    }
    resetForm();
    render(tasks);
    title.focus();
  });
});
cancel.addEventListener("click", () => {
  resetForm();
  title.focus();
});
run(async () => {
  tasks = await api();
  render(tasks);
});
