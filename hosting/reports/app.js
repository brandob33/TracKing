// The private report page. It holds nothing secret: every report comes from the operatorReports
// function, which refuses anyone but the operator (functions/reports.js). Text people wrote is
// only ever put on the page with textContent, never as HTML.
"use strict";

const IDLE_LIMIT = 15 * 60 * 1000;
const main = document.getElementById("main");
const signOutButton = document.getElementById("sign-out");
let call;

// --- Small helpers ---------------------------------------------------------------------------

/** Makes an element: el("p", {class: "muted"}, "text", child). */
function el(tag, props = {}, ...children) {
  const node = document.createElement(tag);
  for (const [key, value] of Object.entries(props)) {
    if (value === undefined || value === false) continue;
    if (key.startsWith("on")) node.addEventListener(key.slice(2), value);
    else if (value === true) node.setAttribute(key, "");
    else node.setAttribute(key, value);
  }
  node.append(...children.flat().filter((c) => c !== null && c !== undefined && c !== false && c !== ""));
  return node;
}

function show(...nodes) {
  main.replaceChildren(...nodes.filter(Boolean));
}

let toastTimer;
function toast(message, isError = false) {
  const box = document.getElementById("toast");
  box.textContent = message;
  box.className = isError ? "error" : "";
  clearTimeout(toastTimer);
  toastTimer = setTimeout(() => { box.textContent = ""; }, isError ? 9000 : 4000);
}

const when = (ms) => ms ? new Date(ms).toLocaleString([], {dateStyle: "medium", timeStyle: "short"}) : "";
const day = (ms) => ms ? new Date(ms).toLocaleDateString([], {weekday: "short", month: "short", day: "numeric"}) : "";
const roles = {coach: "Coach", athlete: "Athlete", parent: "Parent"};

const outcomes = {
  noViolation: "No problem found",
  resolved: "Handled",
  referred: "Passed to the school or police",
  notEnoughInfo: "Not enough information",
  ncmec: "Reported to NCMEC",
  test: "Test",
  coaches: "Handled by the coaches",
};
const steps = {
  viewed: "You opened this report", note: "Note", followUp: "Follow-up set", hidden: "Message hidden",
  locked: "Account locked", unlocked: "Account unlocked", secured: "Records secured",
  closed: "Closed", reopened: "Reopened",
};

function statusText(item) {
  if (item.status === "closed") return outcomes[item.outcome] || "Closed";
  if (item.status === "followUp") return `Follow up ${day(item.followUpAt)}`;
  return "Needs a look";
}

function pills(item) {
  return el("span", {class: "row"},
      item.minorSafety && item.status !== "closed" && el("span", {class: "pill urgent"}, "Urgent"),
      el("span", {class: `pill ${item.status === "closed" ? "done" : ""}`}, statusText(item)));
}

// --- Signing in ------------------------------------------------------------------------------

function showSignIn(message) {
  signOutButton.hidden = true;
  show(el("section", {class: "card sign-in"},
      el("img", {src: "logo.png", alt: "", width: "72", height: "72"}),
      el("h1", {}, "Safety reports"),
      el("p", {class: "muted"}, message || "Only TracKing's owner can open this page."),
      el("button", {class: "main wide", onclick: signIn}, "Sign in with Google")));
}

async function signIn() {
  try {
    const provider = new firebase.auth.GoogleAuthProvider();
    provider.setCustomParameters({prompt: "select_account"});
    await firebase.auth().signInWithPopup(provider);
  } catch (error) {
    if (error.code !== "auth/popup-closed-by-user" && error.code !== "auth/cancelled-popup-request") {
      toast(error.message, true);
    }
  }
}

/** Calls the server. Signs out if it says this account isn't allowed or the sign-in is too old. */
async function ask(data) {
  try {
    return (await call(data)).data;
  } catch (error) {
    if (error.code === "functions/unauthenticated" || error.code === "functions/permission-denied") {
      signOutMessage = error.message;
      await firebase.auth().signOut();
    }
    throw error;
  }
}

let signOutMessage = "";
let idleTimer;
function resetIdle() {
  clearTimeout(idleTimer);
  idleTimer = setTimeout(() => {
    if (!firebase.auth().currentUser) return;
    signOutMessage = "Signed out after 15 minutes without activity.";
    firebase.auth().signOut();
  }, IDLE_LIMIT);
}

// --- The list --------------------------------------------------------------------------------

async function showList() {
  show(el("p", {class: "muted"}, "Loading reports…"));
  const {cases} = await ask({action: "list"});
  const row = (item) => el("li", {}, el("a", {href: `?case=${encodeURIComponent(item.id)}`},
      el("span", {}, el("strong", {}, item.reason || "Report"),
          el("span", {class: "muted small"}, [item.team, when(item.createdAt)].filter(Boolean).join(" · "))),
      pills(item)));
  const active = cases.filter((c) => c.status !== "closed");
  const closed = cases.filter((c) => c.status === "closed");
  show(el("h1", {}, "Safety reports"),
      el("p", {class: "muted"}, active.length ? `${active.length} open` : "Nothing needs you right now."),
      el("ul", {class: "list"}, active.map(row)),
      closed.length > 0 && el("h2", {}, "Closed"),
      closed.length > 0 && el("ul", {class: "list"}, closed.map(row)));
}

// --- One report ------------------------------------------------------------------------------

async function showCase(id) {
  show(el("p", {class: "muted"}, "Loading report…"));
  render(await ask({action: "open", id}));
}

/** Runs a step, then shows the report as it is afterward. */
async function act(item, data, done, button) {
  if (button) button.disabled = true;
  try {
    render(await ask({...data, id: item.id}));
    toast(done);
  } catch (error) {
    toast(error.message, true);
    if (button) button.disabled = false;
  }
}

function render(item) {
  const about = item.report.kind === "contact" ? "Sent through Contact TracKing Safety" : "A reported chat message";
  show(
      el("p", {}, el("a", {href: "./"}, "‹ All reports")),
      el("div", {class: "row"}, el("h1", {}, item.report.reason || "Report"), pills(item)),
      el("p", {class: "muted"}, [about, item.team.name, when(item.createdAt)].filter(Boolean).join(" · ")),
      el("div", {class: "columns"},
          el("div", {}, reportCard(item), peopleCard(item), historyCard(item)),
          el("div", {class: "act"}, item.status === "closed" ? closedCard(item) : actionCard(item), guideCard(item))));
}

function reportCard(item) {
  const card = el("section", {class: "card reported-card"}, el("h2", {}, "What was reported"));
  card.append(el("p", {class: "muted small"}, item.source === "team" ?
    "The team's coaches can see this report too." : "Only you can see this report. The team's coaches can't."));
  if (item.report.note) card.append(el("p", {class: "quote"}, `“${item.report.note}”`));
  if (item.report.kind === "contact") return card;
  const shown = item.context.length ? item.context : [{
    id: item.report.messageID, text: item.report.messageText, senderName: item.sender ? item.sender.name : "",
  }];
  for (const m of shown) {
    const isReported = m.id === item.report.messageID;
    card.append(el("div", {class: `message ${isReported ? "reported" : ""}`},
        el("div", {class: "who"}, [m.senderName || "Unnamed", when(m.sentAt), isReported ? "Reported message" : "",
          m.removedByName ? `removed by ${m.removedByName}` : ""].filter(Boolean).join(" · ")),
        m.text || (m.media ? "" : "(no text)"),
        m.media ? el("div", {class: "muted small"}, `Has a ${m.media === "video" ? "video" : "photo"}. It isn't shown here on purpose.`) : null));
  }
  const media = shown.find((m) => m.mediaPath);
  if (media) {
    card.append(el("p", {class: "small"}, item.secured ? "The file was moved to the preserved folder in Firebase Storage." :
      `To check it, open Firebase Storage and go to ${media.mediaPath}. If it may be sexual content of someone under 18, don't download, copy, or send it. Go straight to Report to NCMEC.`));
  }
  return card;
}

function peopleCard(item) {
  const card = el("section", {class: "card"}, el("h2", {}, "People"));
  const add = (title, p, email) => {
    if (!p) return;
    card.append(el("div", {class: "person"},
        el("dl", {},
            el("dt", {}, title), el("dd", {}, [p.name || "Unnamed", roles[p.role], p.under18 ? "under 18" : ""].filter(Boolean).join(" · ")),
            el("dt", {}, "Contact"), el("dd", {}, [p.email, p.phone].filter(Boolean).join(", ") || "None on file"),
            !p.accountExists || p.locked ? el("dt", {}, "Account") : null,
            !p.accountExists ? el("dd", {}, "Deleted") : p.locked ? el("dd", {}, "Locked") : null),
        email && p.email ? el("div", {class: "row"}, el("a", {class: "button", href: mailto(p.email, email)}, `Email ${p.name || "them"}`)) : null,
        email && p.under18 ? el("p", {class: "muted small"}, "Under 18: copy a parent, unless the report is about their home.") : null));
  };
  const number = item.id.slice(-6).toUpperCase();
  add("Reported by", item.reporter, {
    subject: `Your TracKing report (${number})`,
    body: `Hi,\n\nThank you for telling us. We have your report and we're looking into it. We'll write again when it's decided.\n\n` +
      `If you or anyone else is in danger, call 911 now.\n\nIf anything else happens, reply here.\n\nTracKing Safety`,
  });
  add("Sent by", item.sender);
  // Not for reports about a coach (the coaches aren't told those exist) or urgent ones.
  if (item.source === "team" && !item.minorSafety && item.headCoach && item.headCoach.uid !== (item.sender || {}).uid) {
    add("Head coach", item.headCoach, {
      subject: `A reported message on ${item.team.name || "your team"} (${number})`,
      body: `Hi Coach,\n\nSomeone on your team reported a chat message as "${item.report.reason}". It's in TracKing under Chat > Reports.\n\n` +
        `Please look at it, talk with the athletes involved separately, follow your school's or club's bullying policy, and tell me what you did. ` +
        `Please don't try to work out or share who reported it.\n\nThank you,\nTracKing Safety`,
    });
  }
  return card;
}

const mailto = (to, {subject, body}) =>
  `mailto:${encodeURIComponent(to)}?subject=${encodeURIComponent(subject)}&body=${encodeURIComponent(body)}`;

function historyCard(item) {
  return el("section", {class: "card"}, el("h2", {}, "History"),
      el("ul", {class: "log"}, item.log.slice().reverse().map((e) => el("li", {},
          el("strong", {}, e.outcome ? `${steps[e.action]}: ${outcomes[e.outcome] || e.outcome}` : steps[e.action] || e.action),
          el("span", {class: "muted small"}, ` ${when(e.at)}`),
          e.note ? el("div", {class: "quote"}, e.note) : null))));
}

// --- What you can do -------------------------------------------------------------------------

/** A fold-out step with a form. `fields` are its inputs; `send` gets the submit button. */
function step(title, hint, body, open = false) {
  return el("details", {open, name: "step"}, el("summary", {}, title, el("span", {}, hint)), el("div", {}, body));
}

function form(fields, label, send, style = "main") {
  const button = el("button", {class: `${style} wide`, type: "submit"}, label);
  return el("form", {onsubmit: (event) => { event.preventDefault(); send(button); }}, fields, button);
}

function actionCard(item) {
  const card = el("section", {class: "card"}, el("h2", {}, "What do you want to do?"));
  if (item.coachesClosedIt) card.append(el("p", {class: "notice"}, "The coaches closed this in the app. It stays open here until you close it."));
  const steps = [followUpStep(item), closeStep(item)];
  if (item.minorSafety) steps.unshift(ncmecStep(item));
  else steps.push(ncmecStep(item));
  if (item.isTest) {
    steps.unshift(el("button", {class: "main wide", onclick: (e) => act(item, {action: "test"}, "Closed as a test.", e.target)}, "Mark as Test"),
        el("p", {class: "muted small"}, "You sent this report yourself."));
  }
  card.append(...steps, ...accountSteps(item));
  return card;
}

function followUpStep(item) {
  const local = (offset) => {
    const d = new Date(Date.now() + offset * 86400000);
    return `${d.getFullYear()}-${String(d.getMonth() + 1).padStart(2, "0")}-${String(d.getDate()).padStart(2, "0")}`;
  };
  const note = el("textarea", {id: "follow-note", required: true, minlength: "5",
    placeholder: item.minorSafety ? "Called the parent, waiting to hear back" : "Emailed the head coach, checking what they did"});
  const date = el("input", {id: "follow-date", type: "date", required: true, min: local(1), max: local(item.maxFollowUpDays)});
  date.value = local(item.minorSafety ? 1 : 3);
  return step("Follow up", "Not finished yet. Emails stop until the day you pick.",
      form([el("label", {for: "follow-note"}, "What you did, and what you're waiting for"), note,
        el("label", {for: "follow-date"}, "Remind me on"), date,
        el("p", {class: "muted small"}, `Up to ${item.maxFollowUpDays} days for this kind of report.`)],
      "Save Follow-Up", (b) => act(item, {action: "followUp", note: note.value, date: date.value}, "Follow-up saved.", b)),
      !item.minorSafety && !item.isTest);
}

function closeStep(item) {
  const outcome = el("select", {id: "close-outcome", required: true},
      el("option", {value: ""}, "Choose one"),
      ["resolved", "noViolation", "referred", "notEnoughInfo"].map((key) => el("option", {value: key}, outcomes[key])));
  const note = el("textarea", {id: "close-note", required: true, minlength: "10", placeholder: "What you checked and why it's done"});
  return step("Close", "It's finished, or there was no problem.",
      form([el("label", {for: "close-outcome"}, "How it ended"), outcome,
        el("label", {for: "close-note"}, "Reason"), note],
      "Close Report", (b) => act(item, {action: "close", outcome: outcome.value, note: note.value}, "Report closed.", b)));
}

function ncmecStep(item) {
  const hint = item.minorSafety ? "Sexual content of a minor, grooming, or trafficking. Required by law." :
    "Only if it turns out to be sexual content of a minor, grooming, or trafficking.";
  if (!item.secured) {
    const lock = el("input", {type: "checkbox", id: "secure-lock"});
    lock.checked = !!item.sender && item.sender.accountExists && !item.sender.locked;
    return step("Report to NCMEC", hint, form([
      el("p", {}, "If a child is in danger right now, call 911 first."),
      el("p", {}, "Step 1 of 2. This keeps the records, hides the message, and moves any photo or video where no one in the app can open it."),
      item.sender ? el("label", {class: "check"}, lock, el("span", {}, `Lock ${item.sender.name || "the sender"}'s account`)) : null,
      el("p", {class: "muted small"}, "Don't tell the sender you're reporting them."),
    ], "Secure the Records", (b) => act(item, {action: "secure", lock: !!item.sender && lock.checked}, "Records secured.", b), "danger"), item.minorSafety && !item.isTest);
  }
  const s = item.sender;
  const details = [
    "Provider: BurnsDev (TracKing)", `Reported in the app: ${new Date(item.createdAt).toISOString()}`,
    `Reason given: ${item.report.reason}`, item.report.note && `Reporter's note: ${item.report.note}`,
    item.report.messageText && `Message: ${item.report.messageText}`,
    item.report.messageID && `Message ID: ${item.report.messageID}, chat ID: ${item.report.chatID}, team ID: ${item.team.id}`,
    s && `Sender: ${s.name}, account ${s.uid}`, s && `Sender's email: ${s.email || "none"}, phone: ${s.phone || "none"}`,
    s && `Account made: ${s.accountCreated}, last sign-in: ${s.lastSignIn}`,
  ].filter(Boolean).join("\n");
  const number = el("input", {id: "ncmec-number", required: true, minlength: "4", autocomplete: "off"});
  return step("Report to NCMEC", "Records secured. Now file it.", form([
    el("p", {}, "Step 2 of 2. File the report, then enter its number here."),
    el("div", {class: "row"},
        el("a", {class: "button", href: "https://report.cybertip.org", target: "_blank", rel: "noopener"}, "Open CyberTipline"),
        el("button", {type: "button", onclick: () => navigator.clipboard.writeText(details)
            .then(() => toast("Copied."), () => toast("Couldn't copy.", true))}, "Copy Details")),
    el("label", {for: "ncmec-number"}, "CyberTipline report number"), number,
  ], "Save and Close", (b) => act(item, {action: "ncmec", number: number.value}, "Saved and closed.", b)), true);
}

function accountSteps(item) {
  const nodes = [];
  if (item.report.messageID && !item.hidden) {
    nodes.push(step("Hide the message", "Takes it out of the chat. The text stays on record.",
        el("button", {class: "wide", onclick: (e) => act(item, {action: "hide"}, "Message hidden.", e.target)}, "Hide Message")));
  }
  if (item.sender && item.sender.accountExists) {
    const why = el("textarea", {id: "lock-note", required: true, minlength: "5"});
    nodes.push(item.sender.locked ?
      el("button", {class: "wide", onclick: (e) => act(item, {action: "unlock"}, "Account unlocked.", e.target)}, `Unlock ${item.sender.name || "Account"}`) :
      step("Lock the account", `${item.sender.name || "The sender"} can't use TracKing until you unlock it.`,
          form([el("label", {for: "lock-note"}, "Reason"), why], "Lock Account",
              (b) => act(item, {action: "lock", note: why.value}, "Account locked.", b), "danger")));
  }
  return nodes;
}

function closedCard(item) {
  return el("section", {class: "card"}, el("h2", {}, outcomes[item.outcome] || "Closed"),
      el("p", {}, item.ncmecNumber ? `CyberTipline report ${item.ncmecNumber}. Keep the records for at least 1 year.` : "Nothing more to do. The records are kept."),
      el("div", {class: "row"},
          el("button", {onclick: (e) => act(item, {action: "reopen"}, "Reopened.", e.target)}, "Reopen"),
          item.sender && item.sender.locked ? el("button", {onclick: (e) => act(item, {action: "unlock"}, "Account unlocked.", e.target)}, "Unlock Account") : null));
}

function guideCard(item) {
  if (item.status === "closed" || item.isTest) return null;
  const guide = item.minorSafety ? [
    "Someone in danger now? Call 911.",
    "Sexual content of a minor, grooming, or trafficking? Report to NCMEC today.",
    "Suspected abuse at home, school, or practice? Call the police or child protective services.",
    "Not sure? NCMEC answers day and night at 1-800-843-5678.",
  ] : item.source === "team" ? [
    "A threat to hurt someone, or talk of suicide? Call 911, and treat it as urgent.",
    "Hide the message if it's cruel, hateful, or a threat.",
    "Email the head coach and set a follow-up for 3 days.",
    "At the follow-up: did the coach act, and has it stopped?",
    "Stopped: close it as Handled. Happened again: lock the account and ask the coach to involve the school or club.",
  ] : [
    "A threat to hurt someone, or talk of suicide? Call 911, and treat it as urgent.",
    "This may be about a coach, so don't email the team's coaches.",
    "Write to the person who reported it and ask what happened.",
    "If a coach mistreated an athlete, contact the school's athletic director or the club's director.",
    "Set a follow-up, then close it when they've answered.",
  ];
  return el("section", {class: "card"}, el("h2", {}, "How to handle this one"), el("ol", {}, guide.map((g) => el("li", {}, g))));
}

// --- Start -----------------------------------------------------------------------------------

async function start() {
  // Hosting fills this in for the project (needs a web app in Project settings).
  const config = await (await fetch("/__/firebase/init.json")).json();
  firebase.initializeApp(config);
  // Signed in only until this tab closes.
  await firebase.auth().setPersistence(firebase.auth.Auth.Persistence.SESSION);
  call = firebase.functions().httpsCallable("operatorReports");
  signOutButton.addEventListener("click", () => firebase.auth().signOut());
  for (const event of ["click", "keydown", "scroll"]) addEventListener(event, resetIdle, {passive: true});
  firebase.auth().onAuthStateChanged(async (user) => {
    if (!user) {
      showSignIn(signOutMessage);
      signOutMessage = "";
      return;
    }
    signOutButton.hidden = false;
    resetIdle();
    try {
      const id = new URLSearchParams(location.search).get("case");
      await (id ? showCase(id) : showList());
    } catch (error) {
      if (firebase.auth().currentUser) show(el("p", {class: "notice urgent"}, error.message), el("a", {href: "./"}, "All reports"));
    }
  });
}

start().catch((error) => show(el("p", {class: "notice urgent"}, `The page couldn't start: ${error.message}`)));
