#!/usr/bin/env python3
"""`make ai-config-check`: the agent configuration is complete and consistent.

- the guard's own tests pass;
- `.claude/settings.json` and `.mcp.json` are valid JSON, and the PreToolUse hook runs the guard for every
  tool the guard checks;
- every MCP server has a permission rule, and a server allowed as a whole denies by name its tools that write,
  move or delete files, change the project, synthesize input or run code (the hook does not see MCP tools);
- `.claude/skills` is the relative link `../.agents/skills`, and every skill names itself and says what it is for;
- every project agent pins its model (the agent kit supplies the roles);
- `CLAUDE.md` starts with `@AGENTS.md`.
"""

import glob
import json
import os
import re
import subprocess
import sys

ROOT = os.path.abspath(os.path.join(os.path.dirname(__file__), ".."))
GUARDED_TOOLS = {"Bash", "Edit", "Write", "MultiEdit", "NotebookEdit", "Read", "Grep"}


def load_json(relative, problems):
    try:
        with open(os.path.join(ROOT, relative), encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError) as error:
        problems.append("%s: %s" % (relative, error))
        return None


def check_guard_tests(problems):
    tests = os.path.join(ROOT, ".agents", "hooks", "test_guard.py")
    if not os.path.exists(tests):
        problems.append(".agents/hooks/test_guard.py is missing")
        return
    result = subprocess.run([sys.executable, tests], cwd=ROOT, capture_output=True, text=True)
    if result.returncode != 0:
        problems.append("guard tests failed:\n" + (result.stdout + result.stderr).strip())


def check_hook(settings, problems):
    entries = settings.get("hooks", {}).get("PreToolUse", [])
    for entry in entries:
        tools = set(entry.get("matcher", "").split("|"))
        commands = [hook.get("command", "") for hook in entry.get("hooks", [])]
        if GUARDED_TOOLS <= tools and any("guard.sh" in command for command in commands):
            return
    problems.append(".claude/settings.json: no PreToolUse hook runs guard.sh for %s" % "|".join(sorted(GUARDED_TOOLS)))


# The tools of each MCP server that write, move or delete files, change a project, its settings, entitlements,
# Info.plist or string catalogs, synthesize input or run code. A server allowed whole must deny them by name, since
# the hook never sees an MCP call; a server not listed here cannot be allowed whole.
WRITE_OR_RUN_TOOLS = {
    "xcode": [
        "XcodeWrite", "XcodeUpdate", "XcodeRM", "XcodeMV", "XcodeMakeDir", "RunCodeSnippet", "InvokeDebuggerCommand",
        "AddEntitlement", "AddInfoPlist", "UpdateTargetBuildSetting", "UpdateFileCompilerFlags", "XcodeNewProject",
        "XcodeNewTarget", "StringCatalogEdit", "DeviceInteractionSynthesize",
    ],
}


def check_mcp_rules(settings, servers, problems):
    permissions = settings.get("permissions", {})
    rules = [rule for kind in ("allow", "ask", "deny") for rule in permissions.get(kind, [])]
    allowed = set(permissions.get("allow", []))
    denied = set(permissions.get("deny", []))
    for server in servers:
        prefix = "mcp__" + server
        if not any(rule == prefix or rule.startswith(prefix + "__") for rule in rules):
            problems.append("MCP server %s has no permission rule in .claude/settings.json" % server)
        if {prefix, prefix + "__*"} & allowed:
            tools = WRITE_OR_RUN_TOOLS.get(server)
            if tools is None:
                problems.append("MCP server %s is allowed whole, and its file and code tools are not known" % server)
                continue
            missing = [tool for tool in tools if "%s__%s" % (prefix, tool) not in denied]
            if missing:
                problems.append("MCP server %s is allowed whole without denying %s" % (server, ", ".join(missing)))


def check_skills(problems):
    link = os.path.join(ROOT, ".claude", "skills")
    if not os.path.islink(link) or os.readlink(link) != "../.agents/skills":
        problems.append(".claude/skills must be the relative link ../.agents/skills")
    skills = sorted(glob.glob(os.path.join(ROOT, ".agents", "skills", "*", "SKILL.md")))
    if not skills:
        problems.append(".agents/skills has no SKILL.md")
    for path in skills:
        name = os.path.basename(os.path.dirname(path))
        with open(path, encoding="utf-8") as handle:
            text = handle.read()
        if not re.search(r"^name: %s$" % re.escape(name), text, re.M) or not re.search(r"^description: \S", text, re.M):
            problems.append("%s: needs `name: %s` and a description" % (os.path.relpath(path, ROOT), name))


def check_agents(problems):
    # The agent kit supplies the roles (ADR-CLARIFY-2026-10-28-002); a project agent is optional, but pins its model.
    agents = sorted(glob.glob(os.path.join(ROOT, ".claude", "agents", "*.md")))
    for path in agents:
        with open(path, encoding="utf-8") as handle:
            if not re.search(r"^model: claude-", handle.read(), re.M):
                problems.append("%s: pin a model" % os.path.relpath(path, ROOT))


def check_claude_md(problems):
    try:
        with open(os.path.join(ROOT, "CLAUDE.md"), encoding="utf-8") as handle:
            first = handle.readline().strip()
    except OSError as error:
        problems.append("CLAUDE.md: %s" % error)
        return
    if first != "@AGENTS.md":
        problems.append("CLAUDE.md must start with @AGENTS.md")
    if not os.path.exists(os.path.join(ROOT, "AGENTS.md")):
        problems.append("AGENTS.md is missing")


def main():
    problems = []
    check_guard_tests(problems)
    settings = load_json(".claude/settings.json", problems)
    mcp = load_json(".mcp.json", problems)
    if settings is not None:
        check_hook(settings, problems)
        if mcp is not None:
            check_mcp_rules(settings, mcp.get("mcpServers", {}), problems)
    check_skills(problems)
    check_agents(problems)
    check_claude_md(problems)
    if problems:
        print("\n".join(problems), file=sys.stderr)
        return 1
    print("agent config OK")
    return 0


if __name__ == "__main__":
    sys.exit(main())
