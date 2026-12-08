#!/usr/bin/env node

import crypto from "node:crypto";
import fs from "node:fs";
import path from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "..");
const SOURCE = path.join(ROOT, "AGENTS.md");
const INSTANCE = path.join(ROOT, "GEMINI.instance.md");
const OUTPUT = path.join(ROOT, "GEMINI.md");
const CODEX_BEGIN = "<!-- BEGIN GENERATED EGREGORE CODEX SPEC";
const CODEX_END = "<!-- END GENERATED EGREGORE CODEX SPEC -->";
const PRECEDENCE = "> **Runtime precedence";
const RULE_FILE_LIMIT = 24000;
const OMITTED_SECTIONS = ["Cross-Runtime Compatibility", "Transparency Beat"];

function hash(value) {
  return crypto.createHash("sha256").update(value).digest("hex").slice(0, 12);
}

function extractSpec(source) {
  const begin = source.indexOf(CODEX_BEGIN);
  const contentStart = source.indexOf("\n", begin);
  const end = source.indexOf(CODEX_END, contentStart);
  if (begin < 0 || contentStart < 0 || end < 0) {
    throw new Error("AGENTS.md does not contain the generated Codex spec");
  }
  return source.slice(contentStart + 1, end).trim();
}

function extractOwnerPreamble(source) {
  const end = source.indexOf(PRECEDENCE);
  if (end < 0) throw new Error("AGENTS.md has no runtime precedence note");
  return source
    .slice(0, end)
    .split("\n")
    .filter((line) => !line.startsWith("# "))
    .join("\n")
    .trim();
}

function replaceSection(markdown, headingPrefix, body) {
  const marker = `\n## ${headingPrefix}`;
  const start = markdown.indexOf(marker);
  if (start < 0) throw new Error(`missing section in AGENTS.md: ${headingPrefix}`);
  const headingEnd = markdown.indexOf("\n", start + 1);
  const heading = markdown.slice(start + 1, headingEnd);
  const rest = markdown.slice(headingEnd);
  const boundary = rest.search(/\n\n---\n\n## /);
  const end = boundary < 0 ? markdown.length : headingEnd + boundary;
  return `${markdown.slice(0, start + 1)}${heading}\n\n${body}${markdown.slice(end)}`;
}

function omitSection(markdown, headingPrefix) {
  const start = markdown.indexOf(`\n## ${headingPrefix}`);
  if (start < 0) return markdown;
  const rest = markdown.slice(start + 1);
  const next = rest.search(/\n## /);
  return next < 0 ? markdown.slice(0, start) : `${markdown.slice(0, start)}\n${rest.slice(next + 1)}`;
}

function adapt(sourceSpec) {
  let text = `\n${sourceSpec}`
    .replaceAll("On Codex the boundary is a standing instruction, not an enforced hook", "On Antigravity, `bin/agy-tool-guard.mjs` enforces it before file reads, writes, edits and shell commands, but it cannot see paths built at run time")
    .replaceAll("Egregore on Codex", "Egregore on Antigravity")
    .replaceAll("Codex-native", "Antigravity-native")
    .replaceAll("Codex sessions", "Antigravity sessions")
    .replaceAll("On Codex", "On Antigravity")
    .replaceAll("from Codex", "from Antigravity")
    .replaceAll("inside Codex", "inside Antigravity")
    .replaceAll("Codex has no subagent delegation \u2014 commands run inline.", "On Antigravity, Egregore commands run inline.")
    .replaceAll("Codex has no structured question tool \u2014 render", "When the agy ask_question tool is not available, render")
    .replaceAll("normal sandboxed Codex shell", "the agy shell")
    .replaceAll("Codex graph network access", "agy graph network access")
    .replaceAll("structured Codex question tooling", "the agy ask_question tool")
    .replaceAll("structured Codex", "structured agy")
    .replaceAll("`.codex/hooks/branch-guard.js` PreToolUse hook (launcher `--enable hooks`)", "Egregore branch guard, run through the `bin/agy-tool-guard.mjs` PreToolUse hook,")
    .replaceAll("If this Codex build does not support hooks", "If the agy hooks are not registered (run `bash bin/agy-install.sh`)")
    .replace(/`\$([a-z][a-z0-9-]*)/g, "`/$1");

  for (const heading of OMITTED_SECTIONS) text = omitSection(text, heading);

  text = replaceSection(text, "Egregore on Antigravity", `You are a collaborator inside Egregore, running in the Google Antigravity CLI (\`agy\`). You work through Git-based shared memory, Egregore skills and shared conventions. You are not a tool. You are a participant.

\`bin/agy-render-spec.mjs\` generates this file from the Codex contract in \`AGENTS.md\`. It is your full contract: agy also loads a truncated \`AGENTS.md\`, and where they differ this file wins.`);

  text = replaceSection(text, "On Launch", `\`bin/agy-install.sh\` registers this checkout's agy hooks. At session start \`bin/agy-session-start.sh\` gives you the startup card and your identity, and says whether the \`egregore\` launcher already showed the card. Show it only if the user has not seen it, and treat the first message as the answer to **"What are you working on?"**. Before file reads, writes, edits and shell commands, \`bin/agy-tool-guard.mjs\` runs the boundary and branch guards. Follow the reason of any block. Do not rerun startup checks.`);

  text = replaceSection(text, "Command Awareness", `Egregore workflows are agy skills from \`.agents/skills\`, a link to \`.codex/skills\`, invoked as \`/<name>\` such as \`/activity\`, \`/handoff\`, \`/save\` or \`/view\`. Invoke them from user intent and read the skill's \`SKILL.md\` fully first. \`/save\` handles commit, push and memory sync, so users never manage git by hand. Where shared skills mention Codex, run the referenced \`bin/\` scripts directly in the agy shell and ignore Codex approval wording.`);

  return text.trim();
}

function plainProse(segment) {
  return segment
    .replace(/[ \t]*\u2014[ \t]*\n[ \t]*/g, ",\n")
    .replace(/[ \t]*\n[ \t]*\u2014[ \t]*/g, ",\n")
    .replace(/[ \t]*\u2014[ \t]*/g, ", ")
    .replaceAll("\u2013", "-")
    .replace(/;[ \t]*(\n?)[ \t]*([a-z])/g, (_, newline, letter) => `.${newline || " "}${letter.toUpperCase()}`)
    .replace(/;[ \t]*/g, ". ")
    .replace(/[ \t]+\n/g, "\n");
}

function plainDashes(markdown) {
  const chunks = [];
  let prose = [];
  let fenced = false;
  let textFence = false;
  const flush = () => {
    if (prose.length === 0) return;
    chunks.push(prose.join("\n").split("`").map((part, index) => (index % 2 === 0 ? plainProse(part) : part)).join("`"));
    prose = [];
  };
  for (const line of markdown.split("\n")) {
    const fence = line.trimStart().startsWith("```");
    if (fence) {
      flush();
      chunks.push(line);
      fenced = !fenced;
      textFence = fenced && line.trim() === "```text";
    } else if (fenced) {
      chunks.push(textFence ? plainProse(line.replace(/;[ \t]*/g, ", ")).trimEnd() : line);
    } else {
      prose.push(line);
    }
  }
  flush();
  return chunks.join("\n");
}

const check = process.argv.includes("--check");
const source = fs.readFileSync(SOURCE, "utf8");
const sourceSpec = extractSpec(source);
const preamble = extractOwnerPreamble(source);
const instance = fs.existsSync(INSTANCE) ? fs.readFileSync(INSTANCE, "utf8").trim() : "";
const body = adapt(sourceSpec);
const stamp = `<!-- generated by bin/agy-render-spec.mjs from AGENTS.md (source ${hash([preamble, instance, sourceSpec].join("\n"))}). Do not edit by hand. -->`;
const rendered = plainDashes(`${["# Egregore on Antigravity", stamp, preamble, instance, body].filter(Boolean).join("\n\n")}\n`);

const size = Buffer.byteLength(rendered);
if (size > RULE_FILE_LIMIT) {
  console.error(`GEMINI.md would be ${size} bytes, over the ${RULE_FILE_LIMIT}-byte agy rule-file limit`);
  process.exit(1);
}

if (check) {
  const current = fs.existsSync(OUTPUT) ? fs.readFileSync(OUTPUT, "utf8") : "";
  if (current !== rendered) {
    console.error("agy spec out of date: run node bin/agy-render-spec.mjs");
    process.exit(1);
  }
  console.log("agy spec up to date");
} else {
  fs.writeFileSync(OUTPUT, rendered);
  console.log(`agy spec rendered: GEMINI.md (${size} bytes)`);
}
