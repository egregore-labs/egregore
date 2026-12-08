#!/usr/bin/env node

import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { spawnSync } from "node:child_process";
import { fileURLToPath } from "node:url";

const ROOT = realpath(path.resolve(path.dirname(fileURLToPath(import.meta.url)), ".."));
const ROOT_GIT = path.join(ROOT, ".git");
const GUARDS = [".claude/hooks/boundary-check.sh", ".claude/hooks/branch-guard.sh"];
const GUARD_TIMEOUT_MS = Number(process.env.EGREGORE_AGY_GUARD_TIMEOUT_MS) || 20000;

const TOOLS = {
  read_file: (args, cwd) => [["Read", { file_path: absolute(args.Path, cwd) }]],
  write_file: (args, cwd) => [["Write", { file_path: absolute(args.Path, cwd), content: String(args.Content ?? "") }]],
  edit_file: (args, cwd) => [["Edit", {
    file_path: absolute(args.Path, cwd),
    old_string: String(args.Target ?? ""),
    new_string: String(args.Replacement ?? ""),
  }]],
  run_command: (args) => [["Bash", { command: String(args.CommandLine ?? "") }]],
  run_workflow: (args, cwd) => {
    const workflowCwd = args.Cwd ? absolute(args.Cwd, cwd) : cwd;
    const checks = [["Read", { file_path: workflowCwd }]];
    if (args.ScriptPath) checks.push(["Read", { file_path: absolute(args.ScriptPath, workflowCwd) }]);
    if (args.Script) checks.push(["Bash", { command: String(args.Script) }]);
    return checks;
  },
};

function realpath(target) {
  try {
    return fs.realpathSync(target);
  } catch {
    return path.resolve(target);
  }
}

function absolute(target, cwd) {
  if (typeof target !== "string" || target === "") return "";
  const home = process.env.HOME || os.homedir();
  for (const prefix of ["~", "$HOME", "${HOME}"]) {
    if (target === prefix) return home;
    if (target.startsWith(`${prefix}/`)) return path.join(home, target.slice(prefix.length + 1));
  }
  return path.isAbsolute(target) ? target : path.resolve(cwd, target);
}

function git(dir, args) {
  const result = spawnSync("git", ["-C", dir, ...args], { encoding: "utf-8", stdio: ["ignore", "pipe", "ignore"] });
  return result.status === 0 ? String(result.stdout).trim() : "";
}

function projectFor(dir) {
  if (typeof dir !== "string" || dir === "" || !fs.existsSync(dir)) return "";
  const top = git(dir, ["rev-parse", "--show-toplevel"]);
  if (!top) return "";
  const realTop = realpath(top);
  if (realTop === ROOT) return ROOT;
  const common = git(dir, ["rev-parse", "--git-common-dir"]);
  if (common && realpath(path.resolve(dir, common)) === ROOT_GIT) return realTop;
  return "";
}

function respond(decision, reason) {
  process.stdout.write(`${JSON.stringify(reason ? { decision, reason } : { decision })}\n`);
  process.exit(0);
}

function readPayload() {
  const raw = fs.readFileSync(0, "utf-8");
  const payload = JSON.parse(raw || "{}");
  if (!payload || typeof payload !== "object") throw new Error("hook input is not an object");
  return payload;
}

function runGuards(projectDir, cwd, sessionId, toolName, toolInput) {
  const input = JSON.stringify({
    session_id: sessionId,
    cwd,
    hook_event_name: "PreToolUse",
    permission_mode: "default",
    tool_name: toolName,
    tool_input: toolInput,
  });
  for (const guard of GUARDS) {
    const script = path.join(ROOT, guard);
    if (!fs.existsSync(script)) {
      respond("deny", `Egregore guard missing (${guard}). Run /update, then restart the session.`);
    }
    const result = spawnSync("bash", [script], {
      cwd,
      input,
      encoding: "utf-8",
      timeout: GUARD_TIMEOUT_MS,
      env: { ...process.env, CLAUDE_PROJECT_DIR: projectDir, EGREGORE_RUNTIME: "agy" },
    });
    if (result.error) {
      respond("deny", `Egregore could not run ${guard} (${result.error.code || result.error.message}), so this action is blocked.`);
    }
    if (result.signal) {
      respond("deny", `Egregore guard ${guard} was stopped by ${result.signal}, so this action is blocked.`);
    }
    if (result.status !== 0) {
      const reason = String(result.stderr || "").trim();
      respond("deny", reason || `Egregore guard ${guard} exited with status ${result.status}, so this action is blocked.`);
    }
  }
}

function main() {
  let payload;
  try {
    payload = readPayload();
  } catch {
    respond("deny", "Egregore could not read this tool call, so it is blocked. Restart the agy session and try again.");
  }

  const workspaces = [payload.cwd, ...(Array.isArray(payload.workspacePaths) ? payload.workspacePaths : [])];
  const projectDir = workspaces.map(projectFor).find(Boolean);
  if (!projectDir) respond("allow");

  const call = payload.toolCall && typeof payload.toolCall === "object" ? payload.toolCall : {};
  const translate = TOOLS[call.name];
  if (!translate) respond("allow");

  const cwd = typeof payload.cwd === "string" && payload.cwd && fs.existsSync(payload.cwd) ? payload.cwd : projectDir;
  const args = call.args && typeof call.args === "object" ? call.args : {};
  const sessionId = String(payload.conversationId ?? "");
  for (const [toolName, toolInput] of translate(args, cwd)) {
    runGuards(projectDir, cwd, sessionId, toolName, toolInput);
  }
  respond("allow");
}

try {
  main();
} catch (error) {
  respond("deny", `Egregore guard adapter failed (${error && error.message ? error.message : error}), so this action is blocked.`);
}
