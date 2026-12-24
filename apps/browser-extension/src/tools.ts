/** Every tool, in the order they're listed. The names match the Mac app. */
export const tools = {
  formatter: "Formatter",
  jwt: "JWT",
  base64: "Base64",
  uuid: "UUID",
  password: "Password",
  diff: "Diff",
  timestamp: "Timestamp",
  regex: "Regex Tester",
  hash: "Hash",
  url: "URL",
  cron: "Cron",
  color: "Color",
  text: "Text",
  qr: "QR Code",
};
export type Tool = keyof typeof tools;
