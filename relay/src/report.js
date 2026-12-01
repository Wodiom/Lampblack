// Pure parts of the relay: checking what an app sent and turning it into
// issue and comment text. Kept free of Worker APIs so `node --test` runs them.

/// Every product that reports here. `kinds` maps what the user picked under
/// "What's wrong" to its heading and label; `images` maps image names to
/// their column titles, in order; `required` must be present.
export const PRODUCTS = {
  lampblack: {
    name: "Lampblack",
    kinds: {
      logo: { title: "Logo lost or wrong colour", label: "logo" },
      background: { title: "Background wrong", label: "background" },
      "leave-alone": { title: "Should have been left alone", label: "leave-alone" },
      macos: { title: "macOS's own dark version is bad", label: "macos-version" },
      other: { title: "Something else", label: "other" },
    },
    images: { light: "Original", lampblack: "Lampblack", macos: "macOS" },
    required: "light",
  },
};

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
  const {
    product: productKey,
    productVersion,
    kind,
    app,
    macos,
    iconStyle = "",
    reviewNote = "",
    note = "",
    email = "",
    images,
  } = input;

  if (typeof productKey !== "string" || !Object.hasOwn(PRODUCTS, productKey)) {
    throw new InvalidReport("Unknown product.");
  }
  const product = PRODUCTS[productKey];
  if (typeof kind !== "string" || !Object.hasOwn(product.kinds, kind)) throw new InvalidReport("Unknown report kind.");
  if (!app || typeof app !== "object") throw new InvalidReport("The app is missing.");
  const { name, bundleID, version = "" } = app;
  if (!isString(name, LIMITS.name) || !name.trim()) throw new InvalidReport("The app's name is missing or too long.");
  if (!isString(bundleID, LIMITS.bundleID) || !/^[A-Za-z0-9.\-_]+$/.test(bundleID)) {
    throw new InvalidReport("The app's bundle ID is missing or malformed.");
  }
  for (const [value, what] of [[version, "app version"], [productVersion, `${product.name} version`], [macos, "macOS version"]]) {
    if (!isString(value, LIMITS.version)) throw new InvalidReport(`The ${what} is malformed.`);
  }
  if (!isString(iconStyle, LIMITS.iconStyle)) throw new InvalidReport("The icon style is malformed.");
  if (!isString(reviewNote, LIMITS.reviewNote)) throw new InvalidReport("The review note is too long.");
  if (!isString(note, LIMITS.note)) throw new InvalidReport("The note is too long.");
  if (!isString(email, LIMITS.email)) throw new InvalidReport("Email is too long.");
  if (email && !/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(email.trim())) throw new InvalidReport("That email doesn't look right.");

  if (!images || typeof images !== "object") throw new InvalidReport("The images are missing.");
  const decoded = {};
  for (const key of Object.keys(images)) {
    if (!Object.hasOwn(product.images, key)) throw new InvalidReport("Unknown image.");
    if (typeof images[key] !== "string") throw new InvalidReport("An image is malformed.");
    decoded[key] = decodePNG(images[key]);
  }
  if (!decoded[product.required]) throw new InvalidReport(`The ${product.images[product.required].toLowerCase()} image is missing.`);

  return {
    product: productKey,
    productVersion,
    kind,
    app: { name: name.trim(), bundleID, version },
    macos,
    iconStyle,
    reviewNote: reviewNote.trim(),
    note: note.trim(),
    email: email.trim(),
    images: decoded,
  };
}

/// The labels a report adds: its product, then what's wrong.
export const labels = (report) => [report.product, PRODUCTS[report.product].kinds[report.kind].label];

/// "@someone" would ping that GitHub user; a zero-width space keeps it readable.
const unmention = (text) => text.replace(/@(?=[A-Za-z0-9-])/g, "@\u200B");

/// Newlines and pipes would break the table cell.
const cell = (text) => unmention(text).replace(/\|/g, "\\|").replace(/\s*\n\s*/g, " ");

/// One issue per product and app; the product label and the bundle ID in the
/// title are what later reports find.
export const issueTitle = (report) =>
  `${PRODUCTS[report.product].name}: ${report.app.name} (${report.app.bundleID})`;

export const searchQuery = (repo, report) =>
  `repo:${repo} is:issue is:open label:${report.product} in:title "(${report.app.bundleID})"`;

/// `imageURLs` maps the image names present to their public URLs.
export function reportBody(report, imageURLs) {
  const product = PRODUCTS[report.product];
  const shown = Object.keys(product.images).filter((n) => imageURLs[n]);
  const images = [
    `| ${shown.map((n) => product.images[n]).join(" | ")} |`,
    `| ${shown.map(() => ":---:").join(" | ")} |`,
    `| ${shown.map((n) => `<img src="${imageURLs[n]}" width="128" alt="${product.images[n]}">`).join(" | ")} |`,
  ].join("\n");

  const details = [
    ["Product", `${product.name} ${cell(report.productVersion)}`.trim()],
    ["App", `${cell(report.app.name)} ${cell(report.app.version)}`.trim()],
    ["Bundle ID", `\`${report.app.bundleID}\``],
    ["macOS", cell(report.macos)],
    ["Icon style", cell(report.iconStyle || "Default")],
    ...(report.reviewNote ? [["Generator note", cell(report.reviewNote)]] : []),
    // A code span keeps the address whole and mentions nobody.
    ["Contact", report.email ? `\`${report.email.replace(/[`|]/g, "")}\`` : "none left"],
  ];

  return [
    `### ${product.kinds[report.kind].title}`,
    images,
    ...(report.note ? [unmention(report.note)] : []),
    ["| | |", "|---|---|", ...details.map(([k, v]) => `| ${k} | ${v} |`)].join("\n"),
  ].join("\n\n");
}
