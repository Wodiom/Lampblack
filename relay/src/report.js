// Pure parts of the relay: checking what the app sent and turning it into
// issue and comment text. Kept free of Worker APIs so `node --test` runs them.

/// What the user picked under "What's wrong", and the label it gets.
export const KINDS = {
  logo: "logo",
  background: "background",
  "leave-alone": "leave-alone",
  macos: "macos-version",
  other: "other",
};

const KIND_TITLES = {
  logo: "Logo lost or wrong colour",
  background: "Background wrong",
  "leave-alone": "Should have been left alone",
  macos: "macOS's own dark version is bad",
  other: "Something else",
};

export const IMAGE_NAMES = ["light", "lampblack", "macos"];
const IMAGE_TITLES = { light: "Original", lampblack: "Lampblack", macos: "macOS" };

const LIMITS = {
  name: 120,
  bundleID: 255,
  version: 64,
  iconStyle: 64,
  reviewNote: 500,
  note: 5000,
  email: 254,
  // A 256 px PNG of an icon is well under this.
  imageBytes: 400 * 1024,
};

const PNG_SIGNATURE = [0x89, 0x50, 0x4e, 0x47, 0x0d, 0x0a, 0x1a, 0x0a];

export class InvalidReport extends Error {}

const isString = (v, max) => typeof v === "string" && v.length <= max;

function decodePNG(base64) {
  let bytes;
  try {
    bytes = Uint8Array.from(atob(base64), (c) => c.charCodeAt(0));
  } catch {
    throw new InvalidReport("An image isn't valid base64.");
  }
  if (bytes.length > LIMITS.imageBytes) throw new InvalidReport("An image is too large.");
  if (!PNG_SIGNATURE.every((b, i) => bytes[i] === b)) throw new InvalidReport("An image isn't a PNG.");
  return bytes;
}

/// Throws InvalidReport with a message the app can show; returns the report
/// with only the fields we know about and the images decoded.
export function validate(input) {
  if (!input || typeof input !== "object") throw new InvalidReport("Report must be a JSON object.");
  const { kind, app, lampblack, macos, iconStyle = "", reviewNote = "", note = "", email = "", images } = input;

  if (!Object.hasOwn(KINDS, kind)) throw new InvalidReport("Unknown report kind.");
  if (!app || typeof app !== "object") throw new InvalidReport("The app is missing.");
  const { name, bundleID, version = "" } = app;
  if (!isString(name, LIMITS.name) || !name.trim()) throw new InvalidReport("The app's name is missing or too long.");
  if (!isString(bundleID, LIMITS.bundleID) || !/^[A-Za-z0-9.\-_]+$/.test(bundleID)) {
    throw new InvalidReport("The app's bundle ID is missing or malformed.");
  }
  for (const [value, what] of [[version, "app version"], [lampblack, "Lampblack version"], [macos, "macOS version"]]) {
    if (!isString(value, LIMITS.version)) throw new InvalidReport(`The ${what} is malformed.`);
  }
  if (!isString(iconStyle, LIMITS.iconStyle)) throw new InvalidReport("The icon style is malformed.");
  if (!isString(reviewNote, LIMITS.reviewNote)) throw new InvalidReport("The review note is too long.");
  if (!isString(note, LIMITS.note)) throw new InvalidReport("The note is too long.");
  if (!isString(email, LIMITS.email)) throw new InvalidReport("Email is too long.");
  if (email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.trim())) throw new InvalidReport("That email doesn't look right.");

  if (!images || typeof images !== "object") throw new InvalidReport("The icons are missing.");
  const decoded = {};
  for (const key of Object.keys(images)) {
    if (!IMAGE_NAMES.includes(key)) throw new InvalidReport("Unknown image.");
    if (typeof images[key] !== "string") throw new InvalidReport("An image is malformed.");
    decoded[key] = decodePNG(images[key]);
  }
  if (!decoded.light) throw new InvalidReport("The original icon is missing.");

  return {
    kind,
    app: { name: name.trim(), bundleID, version },
    lampblack,
    macos,
    iconStyle,
    reviewNote: reviewNote.trim(),
    note: note.trim(),
    email: email.trim(),
    images: decoded,
  };
}

/// "@someone" would ping that GitHub user; a zero-width space keeps it readable.
const unmention = (text) => text.replace(/@(?=[A-Za-z0-9-])/g, "@\u200B");

/// Newlines and pipes would break the table cell.
const cell = (text) => unmention(text).replace(/\|/g, "\\|").replace(/\s*\n\s*/g, " ");

/// One issue per app; the bundle ID in the title is what later reports find.
export const issueTitle = (report) => `${report.app.name} (${report.app.bundleID})`;

export const searchQuery = (repo, report) => `repo:${repo} is:issue is:open in:title "(${report.app.bundleID})"`;

/// `imageURLs` maps the image names present to their public URLs.
export function reportBody(report, imageURLs) {
  const shown = IMAGE_NAMES.filter((n) => imageURLs[n]);
  const images = [
    `| ${shown.map((n) => IMAGE_TITLES[n]).join(" | ")} |`,
    `| ${shown.map(() => ":---:").join(" | ")} |`,
    `| ${shown.map((n) => `<img src="${imageURLs[n]}" width="128" alt="${IMAGE_TITLES[n]}">`).join(" | ")} |`,
  ].join("\n");

  const details = [
    ["App", `${cell(report.app.name)} ${cell(report.app.version)}`.trim()],
    ["Bundle ID", `\`${report.app.bundleID}\``],
    ["Lampblack", cell(report.lampblack)],
    ["macOS", cell(report.macos)],
    ["Icon style", cell(report.iconStyle || "Default")],
    ...(report.reviewNote ? [["Generator note", cell(report.reviewNote)]] : []),
    // A code span keeps the address whole and mentions nobody.
    ["Contact", report.email ? `\`${report.email.replace(/[`|]/g, "")}\`` : "none left"],
  ];

  return [
    `### ${KIND_TITLES[report.kind]}`,
    images,
    ...(report.note ? [unmention(report.note)] : []),
    ["| | |", "|---|---|", ...details.map(([k, v]) => `| ${k} | ${v} |`)].join("\n"),
  ].join("\n\n");
}
