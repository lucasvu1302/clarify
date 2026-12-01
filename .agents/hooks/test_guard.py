#!/usr/bin/env python3
"""Pins the Claude Code guard's decisions by running guard.sh on hook payloads.

The guard only classifies a call; nothing here is executed. HOME points at a throwaway folder with placeholder
credential and Claude Code files, so those rules are tested without touching real ones. The repository rules use
this checkout's paths, which are only named, never written; the nested-repository rule runs a copy of the guard in a
throwaway repository. HookWiringTests checks that `.claude/settings.json` still sends every tool the guard checks to
guard.sh and names each MCP tool on its own. Run with `make ai-config-check` or
`python3 .agents/hooks/test_guard.py`.
"""

import ast
import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import unittest

ROOT = Path(__file__).resolve().parents[2]
GUARD = ROOT / ".agents/hooks/guard.sh"
FIXTURE_FILES = [
    ".ssh/id_ed25519",
    ".ssh/id_ed25519.pub",
    ".ssh/config",
    ".ssh/known_hosts",
    ".aws/credentials",
    ".aws/config",
    ".claude/.credentials.json",
    ".claude/settings.json",
    ".claude/projects/-x/abc.jsonl",
    ".claude/projects/-x/memory/note.md",
    ".claude/plans/plan.md",
    ".claude.json",
    "Library/Mail/V10/MailData/Envelope Index",
    "Library/Application Support/com.apple.TCC/TCC.db",
    "Documents/notes.txt",
]
# An environment variable no test sets, for targets the guard cannot resolve.
UNSET = "$CLARIFY_GUARD_TEST_UNSET"


class GuardTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.tmp = tempfile.TemporaryDirectory()
        cls.home = os.path.realpath(cls.tmp.name)
        for name in FIXTURE_FILES:
            path = Path(cls.home, name)
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text("placeholder")

    @classmethod
    def tearDownClass(cls):
        cls.tmp.cleanup()

    def decision(self, payload, guard=GUARD, path=None, extra_env=None):
        env = {key: value for key, value in os.environ.items()
               if key != UNSET[1:] and key != "CLARIFY_GUARD_ROOT"}
        env["HOME"] = self.home
        if path is not None:
            env["PATH"] = path
        env.update(extra_env or {})
        done = subprocess.run(["/bin/bash", str(guard)], input=json.dumps(payload), capture_output=True, text=True,
                              check=True, env=env)
        if not done.stdout.strip():
            return "allow"
        return json.loads(done.stdout)["hookSpecificOutput"]["permissionDecision"]

    def check(self, tool, key, cases, guard=GUARD, extra_env=None):
        for value, expected, *cwd in cases:
            with self.subTest(tool=tool, value=value, cwd=cwd):
                payload = {"tool_name": tool, "tool_input": {key: value}, "cwd": str(cwd[0]) if cwd else str(ROOT)}
                self.assertEqual(self.decision(payload, guard=guard, extra_env=extra_env), expected)

    def test_workspace_root(self):
        # The workspace hook runs app/'s guard with CLARIFY_GUARD_ROOT set to the workspace, which holds app/ and
        # web/, each its own repository: their top-level entries stay protected, their build output does not.
        with tempfile.TemporaryDirectory() as folder:
            workspace = Path(os.path.realpath(folder))
            app = workspace / "app"
            (app / ".agents/hooks").mkdir(parents=True)
            for name in ("guard.sh", "guard.py"):
                shutil.copy(ROOT / ".agents/hooks" / name, app / ".agents/hooks")
            for name in ("app/.git", "app/ClarifyKit/Sources/Old", "app/build", "web/.git", "web/src",
                         "web/node_modules", "web/dist"):
                (workspace / name).mkdir(parents=True)
            guard = app / ".agents/hooks/guard.sh"
            self.check("Bash", "command", [
                ("rm -rf app/ClarifyKit", "deny", workspace),
                ("rm -rf app/*", "deny", workspace),
                ("cd app && rm -rf ClarifyKit", "deny", workspace),
                ("rm -rf ClarifyKit", "deny", app),
                ("rm -rf web/src", "deny", workspace),
                ("rm -rf app web", "deny", workspace),
                ("rm -rf \"$(git rev-parse --show-toplevel)\"", "deny", workspace),
                ("rm -rf \"$(git rev-parse --show-toplevel)\"", "deny", app),
                ("rm -rf web/node_modules web/dist", "allow", workspace),
                ("rm -rf app/build", "allow", workspace),
                ("rm -rf app/ClarifyKit/Sources/Old", "allow", workspace),
                ("rm -rf \"$(git rev-parse --show-toplevel)/build\"", "allow", app),
            ], guard=guard, extra_env={"CLARIFY_GUARD_ROOT": str(workspace)})
            # A root that does not hold the guard's repository is ignored: the guard judges its own repository.
            self.check("Bash", "command", [
                ("rm -rf ClarifyKit", "deny", app),
                ("rm -rf build", "allow", app),
            ], guard=guard, extra_env={"CLARIFY_GUARD_ROOT": "/private/tmp"})

    def test_build_output_names(self):
        self.check("Bash", "command", [
            ("rm -rf dist .astro node_modules coverage", "allow"),
            ("rm -rf ClarifyKit/coverage", "allow"),
        ])

    def test_launchctl_state_changes(self):
        # Performance's switches and the helper run these; agents give the owner the command instead.
        self.check("Bash", "command", [
            ("launchctl disable gui/501/com.example.agent", "deny"),
            ("launchctl enable system/com.vendor.daemon", "deny"),
            ("launchctl bootout gui/501 /tmp/x.plist", "deny"),
            ("launchctl bootout system /Library/LaunchDaemons/com.vendor.daemon.plist", "deny"),
            ("launchctl bootstrap gui/501 ~/Library/LaunchAgents/com.example.agent.plist", "deny"),
            ("launchctl load -w ~/Library/LaunchAgents/com.example.agent.plist", "deny"),
            ("launchctl unload ~/Library/LaunchAgents/com.example.agent.plist", "deny"),
            ("launchctl kickstart -k gui/501/com.example.agent", "deny"),
            ("/bin/launchctl remove com.example.agent", "deny"),
            # asuser and bsexec run another command, which is judged as if run alone.
            ("launchctl asuser 501 launchctl disable gui/501/com.example.agent", "deny"),
            ("launchctl bsexec 1 /bin/launchctl bootout system/com.vendor.daemon", "deny"),
            ("launchctl asuser 501 launchctl print gui/501", "allow"),
            ("launchctl print-disabled gui/501", "allow"),
            ("launchctl print gui/501/com.example.agent", "allow"),
            ("launchctl list", "allow"),
            ("launchctl help", "allow"),
        ])

    def test_recursive_deletes(self):
        self.check("Bash", "command", [
            ("rm -rf /", "deny"),
            ("rm -rf ~", "deny"),
            ("rm -rf \"$HOME\"", "deny"),
            ("rm -rf /Users", "deny"),
            ("rm -rf .", "deny"),
            ("rm -rf ..", "deny"),
            (f"rm -rf {ROOT}", "deny"),
            ("rm -rf ClarifyKit", "deny"),
            ("rm -rf Clarify.xcodeproj scripts", "deny"),
            ("rm -rf .git", "deny"),
            ("rm -rf .git/hooks", "deny"),
            ("rm -rf ~/Documents", "deny"),
            ("rm -rf ../switchboard", "deny"),
            ("rm -rf /tmp/clarify-check", "deny"),
            ("rm -rf ~/Library/Developer/Xcode/DerivedData/Clarify-abc", "deny"),
            (f"rm -rf \"{UNSET}\"/x", "deny"),
            ("rm -rf $(cat build/list.txt)", "deny"),
            ("rm -rf \"$(git rev-parse --show-toplevel)\"", "deny"),
            (f"cd \"{UNSET}\" && rm -rf build", "deny"),
            ("echo build | xargs rm -rf", "deny"),
            ("find ~/Library/Caches -name 'com.lucasvu-labs.*' -delete", "deny"),
            ("find /tmp -delete", "deny"),
            ("find . -name .git -delete", "deny", ROOT / "build"),
            # A `..` after a glob climbs out of build/.
            ("rm -rf build/*/../..", "deny"),
            ("rm -rf build/*/../../Clarify", "deny"),
            ("rm -rf build/*/../parity", "allow"),
            ("rm -rf build DerivedData .build .tmp", "allow"),
            ("rm -rf build/parity build/DerivedData/Build", "allow"),
            ("rm -rf ClarifyKit/.build", "allow"),
            ("rm -rf ClarifyKit/Sources/ClarifyData/Old", "allow"),
            ("rm -rf /private/tmp/claude-501/scratch/x", "allow"),
            ("rm -rf /tmp/claude-501/scratch/x", "allow"),
            ("rm -rf build 2>/dev/null", "allow"),
            ("rm -rf \"$(pwd)/build\"", "allow"),
            ("find build -name '*.o' -delete", "allow"),
            ("rm -f build/log.txt", "allow"),
            ("make clean", "allow"),
        ])

    def test_deletes_outside_the_repo(self):
        self.check("Bash", "command", [
            ("rm -f build/log.txt ~/Documents/notes.txt", "deny"),
            ("rm ~/Library/Preferences/com.lucasvu-labs.clarify.plist", "deny"),
            ("rm -f ../switchboard/notes.md", "deny"),
            ("unlink /tmp/clarify.pid", "deny"),
            ("trash ~/Documents/notes.txt", "deny"),
            ("rm /private/tmp/claude-501/scratch/x.txt", "allow"),
            ("rm log.txt", "allow", ROOT / "build"),
            # Project memory and plans, which agents may write, may go too.
            ("rm ~/.claude/projects/-x/memory/note.md", "allow"),
            ("rm ~/.claude/plans/plan.md", "allow"),
            # A target it cannot place passes, as for other writes.
            (f"rm -f \"{UNSET}\"", "allow"),
        ])

    def test_nested_repository(self):
        with tempfile.TemporaryDirectory() as folder:
            repo = Path(os.path.realpath(folder))
            (repo / ".agents/hooks").mkdir(parents=True)
            for name in ("guard.sh", "guard.py"):
                shutil.copy(ROOT / ".agents/hooks" / name, repo / ".agents/hooks")
            for name in ("vendor/kit/.git", "vendor/notes"):
                (repo / name).mkdir(parents=True)
            self.check("Bash", "command", [
                ("rm -rf vendor/kit", "deny", repo),
                ("rm -rf vendor/notes", "allow", repo),
            ], guard=repo / ".agents/hooks/guard.sh")

    def test_removing_a_symbolic_link_leaves_its_target(self):
        # rm, unlink and trash take the link away, so the link's own place counts; shred and every other write go
        # through it. Runs a copy of the guard in a throwaway repository with real links.
        with tempfile.TemporaryDirectory() as folder:
            repo = Path(os.path.realpath(folder))
            (repo / ".agents/hooks").mkdir(parents=True)
            for name in ("guard.sh", "guard.py"):
                shutil.copy(ROOT / ".agents/hooks" / name, repo / ".agents/hooks")
            (repo / ".git/hooks").mkdir(parents=True)
            (repo / ".git/config").write_text("[core]\n")
            (repo / "build/dmg-staging").mkdir(parents=True)
            (repo / "build/git-link").symlink_to("../.git")
            (repo / "build/file-link").symlink_to("../.git/config")
            (repo / "build/dmg-staging/Applications").symlink_to("/Applications")
            guard = repo / ".agents/hooks/guard.sh"
            self.check("Bash", "command", [
                ("rm build/file-link", "allow", repo),
                ("unlink build/file-link", "allow", repo),
                ("rm -rf build/git-link", "allow", repo),
                ("rm build/dmg-staging/Applications", "allow", repo),
                # A trailing slash or a name inside follows the link, and so does a write.
                ("rm -rf build/git-link/", "deny", repo),
                ("rm build/git-link/config", "deny", repo),
                ("shred -u build/file-link", "deny", repo),
                ("echo x > build/file-link", "deny", repo),
            ], guard=guard)
            self.check("Write", "file_path", [(str(repo / "build/file-link"), "deny", repo)], guard=guard)

    def test_git_directory(self):
        self.check("Write", "file_path", [(str(ROOT / ".git/config"), "deny"), (str(ROOT / ".gitignore"), "allow")])
        self.check("Bash", "command", [
            ("echo ref > .git/HEAD", "deny"),
            ("cp build/pre-commit .git/hooks/pre-commit", "deny"),
            ("sed -i '' 's/a/b/' .git/config", "deny"),
            ("git status --short && git diff && git log --oneline -5", "allow"),
            ("git add -A", "allow"),
        ])

    def test_global_claude_config(self):
        home = self.home
        self.check("Write", "file_path", [
            (f"{home}/.claude/settings.json", "deny"),
            (f"{home}/.claude/agents/explorer.md", "deny"),
            (f"{home}/.claude/CLAUDE.md", "deny"),
            (f"{home}/.claude/projects/-x/abc.jsonl", "deny"),
            (f"{home}/.claude.json", "deny"),
            (f"{home}/.claude/projects/-x/memory/MEMORY.md", "allow"),
            (f"{home}/.claude/plans/plan.md", "allow"),
            (str(ROOT / ".claude/settings.json"), "allow"),
        ])
        self.check("Edit", "file_path", [(f"{home}/.claude/settings.json", "deny"),
                                         (f"{home}/.claude/plans/plan.md", "allow")])
        self.check("Bash", "command", [
            ("echo '{}' > ~/.claude/settings.json", "deny"),
            ("sed -i '' 's/a/b/' ~/.claude/settings.json", "deny"),
            ("cp .claude/agents/explorer.md ~/.claude/agents/", "deny"),
            ("rm ~/.claude/projects/-x/abc.jsonl", "deny"),
            ("mv ~/.claude ~/.claude-old", "deny"),
            ("echo note >> ~/.claude/projects/-x/memory/note.md", "allow"),
            ("cp build/plan.md ~/.claude/plans/plan.md", "allow"),
            ("cat ~/.claude/settings.json", "allow"),
        ])

    def test_keychain_and_credentials(self):
        home = self.home
        self.check("Bash", "command", [
            ("security find-generic-password -s 'Claude Safe Storage' -w", "deny"),
            ("security find-internet-password -s github.com -w", "deny"),
            ("security find-identity -v -p codesigning", "deny"),
            ("security dump-keychain -d login.keychain-db", "deny"),
            ("security export -k login.keychain-db -t identities -f pkcs12 -o build/id.p12", "deny"),
            ("security delete-generic-password -s example", "deny"),
            ("security list-keychains", "allow"),
            ("cat ~/.ssh/id_ed25519", "deny"),
            ("cat ~/.ssh/*", "deny"),
            ("cat < ~/.ssh/id_ed25519", "deny"),
            ("cp ~/.ssh/id_ed25519 build/key", "deny"),
            ("head -c 64 ~/.aws/credentials", "deny"),
            ("cat ~/.claude/.credentials.json", "deny"),
            ("jq . ~/.claude.json", "deny"),
            ("cd ~ && cat .claude.json", "deny"),
            (f"cd \"{UNSET}\" && cat .credentials.json", "deny"),
            ("grep -r token ~", "deny"),
            ("rg password ~/.ssh", "deny"),
            ("rg token", "deny", home),
            ("tar -czf build/aws.tgz ~/.aws", "deny"),
            ("zip -r build/claude.zip ~/.claude", "deny"),
            ("find ~/.ssh -type f -exec cat {} +", "deny"),
            ("find ~/.ssh -name 'id_*' | xargs cat", "deny"),
            ("echo ~/.aws/credentials | xargs cat", "deny"),
            ("cat ~/.ssh/id_ed25519.pub ~/.ssh/config ~/.ssh/known_hosts", "allow"),
            ("cat ~/.aws/config", "allow"),
            ("ls -la ~/.ssh ~/.claude.json", "allow"),
            ("grep -n '~/.claude.json' AGENTS.md", "allow"),
            ("rg -n 'aws/credentials' .agents", "allow"),
            ("cat ~/.claude/projects/-x/abc.jsonl", "allow"),
            ("cp -R Clarify ~/Documents/", "allow"),
        ])
        self.check("Read", "file_path", [
            (f"{home}/.ssh/id_ed25519", "deny"),
            (f"{home}/.aws/credentials", "deny"),
            (f"{home}/.claude/.credentials.json", "deny"),
            (f"{home}/.claude.json", "deny"),
            (f"{home}/.ssh/id_ed25519.pub", "allow"),
            (f"{home}/.ssh/config", "allow"),
            (str(ROOT / "README.md"), "allow"),
        ])
        self.check("Grep", "path", [
            (home, "deny"),
            (f"{home}/.ssh", "deny"),
            (f"{home}/.aws", "deny"),
            (f"{home}/.claude", "deny"),
            (f"{home}/.claude/projects", "allow"),
            (str(ROOT), "allow"),
            ("", "allow"),
        ])

    def test_privilege_escalation(self):
        self.check("Bash", "command", [
            ("sudo ls /var/root", "deny"),
            ("sudo -u root make build", "deny"),
            ("env FOO=1 sudo -E true", "deny"),
            ("nohup sudo true &", "deny"),
            ("bash -c 'sudo purge'", "deny"),
            ("echo secret | sudo -S true", "deny"),
            ("su -c true root", "deny"),
            ("find . -name x -exec sudo rm {} +", "deny"),
            ("echo x | xargs sudo rm", "deny"),
            ("osascript -e 'do shell script \"true\" with administrator privileges'", "deny"),
            ("osascript <<'EOF'\ndo shell script \"true\" with administrator privileges\nEOF", "deny"),
            ("grep -n sudo AGENTS.md", "allow"),
        ])

    def test_disk_and_system_commands(self):
        self.check("Bash", "command", [
            ("diskutil eraseDisk APFS Empty disk4", "deny"),
            ("diskutil eraseVolume APFS Empty disk4s1", "deny"),
            ("diskutil partitionDisk disk4 GPT APFS Empty 100%", "deny"),
            ("diskutil apfs deleteVolume disk3s7", "deny"),
            ("diskutil apfs deleteContainer disk4", "deny"),
            ("newfs_apfs /dev/disk4s1", "deny"),
            ("dd if=/dev/zero of=/dev/disk4 bs=1m", "deny"),
            ("cat build/image.img > /dev/rdisk4", "deny"),
            ("csrutil status", "deny"),
            ("csrutil disable", "deny"),
            ("nvram -p", "deny"),
            ("spctl --master-disable", "deny"),
            ("spctl --global-disable", "deny"),
            ("shutdown -h now", "deny"),
            ("reboot", "deny"),
            ("diskutil list", "allow"),
            ("diskutil apfs list", "allow"),
            ("dd if=/dev/zero of=build/blank.img bs=1m count=1", "allow"),
            ("spctl --assess --type execute -vv build/DerivedData/Build/Products/Release/Clarify.app", "allow"),
            ("make build 2>&1 | tail -5", "allow"),
            ("swift build > /dev/null 2>&1", "allow"),
        ])

    def test_claude_processes(self):
        self.check("Bash", "command", [
            ("killall Claude", "deny"),
            ("pkill -f claude", "deny"),
            ("kill -9 $(pgrep -x Claude)", "deny"),
            ("pgrep -x Claude | xargs kill", "deny"),
            ("launchctl kill SIGTERM gui/501/com.anthropic.claudefordesktop", "deny"),
            ("kill -TERM $(pgrep -f /Applications/Claude.app)", "deny"),
            # Claude Code can run from ~/.claude/local.
            ("pkill -f ~/.claude/local/claude", "deny"),
            ("kill 12345", "allow"),
            # Claude Code's scratch, CLAUDE.md and CLAUDE_* variables do not name Claude.
            ("kill $(cat /private/tmp/claude-501/scratch/app.pid)", "allow"),
            ("pkill -f /private/tmp/claude-501/scratch/server.py", "allow"),
            ("kill 12345; grep -n kill CLAUDE.md", "allow"),
            ("kill \"$CLAUDE_CODE_PID_TEST\" 2>/dev/null; true", "allow"),
            ("pkill -x Clarify", "allow"),
            ("killall Clarify", "allow"),
            ("osascript -e 'quit app \"Claude\"'", "deny"),
        ])

    def test_maintenance_and_permission_commands(self):
        # The forms that change this Mac are denied, so the owner runs them; those that only read pass.
        self.check("Bash", "command", [
            ("purge", "deny"),
            ("/usr/bin/purge", "deny"),
            ("dscacheutil -flushcache", "deny"),
            ("killall -HUP mDNSResponder", "deny"),
            ("pkill -HUP mDNSResponder", "deny"),
            ("killall Finder", "deny"),
            ("killall -c Finder", "deny"),
            # killall with -u or -t and no name signals every process of that user or terminal.
            ("killall -u \"$USER\"", "deny"),
            ("killall -t ttys001", "deny"),
            # killall reads options only before the first name, so -u and Finder are names here.
            ("killall Clarify -u Finder", "deny"),
            ("mdutil -E /", "deny"),
            ("mdutil -i off /", "deny"),
            ("mdutil -d /", "deny"),
            ("mdutil -p /Volumes/Share", "deny"),
            ("mdutil -r /System/Library/Spotlight/Chat.mdimporter", "deny"),
            ("mdutil -X /", "deny"),
            ("mdimport -f /", "deny"),
            ("mdimport -i build/sample.txt", "deny"),
            ("mdimport -r /System/Library/Spotlight/Chat.mdimporter", "deny"),
            ("mdimport /", "deny"),
            # getopt gives -t to -d as its level, so this imports /.
            ("mdimport -d -t /", "deny"),
            ("periodic daily weekly", "deny"),
            ("tmutil thinlocalsnapshots / 1000000000 4", "deny"),
            ("tmutil deletelocalsnapshots 2026-10-26-120000", "deny"),
            ("bash -c 'periodic daily'", "deny"),
            ("osascript -e 'tell application \"System Events\" to get the path of every login item'", "deny"),
            ("sqlite3 \"$HOME/Library/Mail/V10/MailData/Envelope Index\" 'VACUUM;'", "deny"),
            ("sqlite3 ~/Library/Application\\ Support/com.apple.TCC/TCC.db 'select service from access'", "deny"),
            # Chrome's profile holds the cookies and history Protection's Remove changes (ADR-CLARIFY-2026-11-30-003).
            ("sqlite3 ~/Library/Application\\ Support/Google/Chrome/Default/History 'DELETE FROM downloads'", "deny"),
            ("sqlite3 -readonly \"$HOME/Library/Application Support/Google/Chrome/Profile 1/Network/Cookies\" .tables",
             "deny"),
            ("defaults write com.lucasvu-labs.clarify soundsEnabled -bool false", "deny"),
            ("defaults delete com.lucasvu-labs.clarify", "deny"),
            ("defaults import com.lucasvu-labs.clarify build/settings.plist", "deny"),
            ("tccutil reset All com.lucasvu-labs.clarify", "deny"),
            ("xattr -d com.clarify.tcc.probe /Applications/Safari.app/Contents/Info.plist", "deny"),
            ("dscacheutil -q host -a name example.com", "allow"),
            ("mdutil -s /", "allow"),
            ("mdimport -L", "allow"),
            ("mdimport -t -d2 build/sample.txt", "allow"),
            ("mdimport -t -d 2 build/sample.txt", "allow"),
            ("tmutil listlocalsnapshots /", "allow"),
            ("tmutil destinationinfo", "allow"),
            ("killall -9 Clarify", "allow"),
            ("defaults read com.lucasvu-labs.clarify", "allow"),
            ("sqlite3 build/test.db .tables", "allow"),
            ("sqlite3 build/chrome/Default/History .tables", "allow"),
            ("xattr -l /Applications/Safari.app", "allow"),
            ("mdls build/DerivedData/Build/Products/Debug/Clarify.app", "allow"),
        ])

    def test_env_files_pass(self):
        # Clarify keeps no secrets, so environment files are written like any other file (owner, 2026-10-26).
        self.check("Write", "file_path", [(str(ROOT / ".env"), "allow"), (str(ROOT / ".env.local"), "allow")])
        self.check("Bash", "command", [
            ("echo KEY=x > .env", "allow"),
            ("cp .env.example .env.development", "allow"),
        ])

    def test_git_and_github(self):
        self.check("Bash", "command", [
            # Pushing, publishing and the commands that lose work are denied, so the owner runs them.
            ("git push origin develop", "deny"),
            ("git push --force-with-lease", "deny"),
            ("git reset --hard HEAD~1", "deny"),
            ("git clean -fd build", "deny"),
            ("git branch -D feature/port", "deny"),
            ("git branch --delete --force feature/port", "deny"),
            ("git -c alias.ship=push ship", "deny"),
            ("bash -c 'git push'", "deny"),
            ("gh pr merge 3 --squash", "deny"),
            ("gh release create v1.0.0 build/Clarify.dmg", "deny"),
            # Commits, tags, merges and rebases pass: they wait on the owner's word (AGENTS.md, Git).
            ("git commit -m 'feat: port'", "allow"),
            ("git -C ClarifyKit commit --amend --no-edit", "allow"),
            ("git tag v1.0.0", "allow"),
            ("git tag -d v1.0.0", "allow"),
            ("git merge --squash feature/port", "allow"),
            ("git rebase develop", "allow"),
            ("bash -c 'git commit -m x'", "allow"),
            ("git tag", "allow"),
            ("git tag -l 'v*'", "allow"),
            ("git tag --contains HEAD", "allow"),
            ("git merge-base develop main", "allow"),
            ("git reset HEAD ClarifyKit/Package.swift", "allow"),
            ("git clean -n -d", "allow"),
            ("git branch -d feature/port", "allow"),
            ("git branch --list", "allow"),
            ("gh pr view 3", "allow"),
            ('grep -n "git push" AGENTS.md', "allow"),
        ])

    def test_guard_failures_ask(self):
        cwd = str(ROOT)
        # A payload the guard cannot read asks instead of allowing silently.
        self.assertEqual(self.decision({"tool_name": "Bash", "tool_input": ["rm -rf /"], "cwd": cwd}), "ask")
        # Something that is not a hook payload is not a tool call: nothing to check.
        self.assertEqual(self.decision([]), "allow")
        # No python3 on PATH.
        self.assertEqual(self.decision({"tool_name": "Bash", "tool_input": {"command": "ls"}}, path="/nonexistent"),
                         "ask")
        # guard.py itself broken.
        with tempfile.TemporaryDirectory() as folder:
            for name in ("guard.sh", "guard.py"):
                shutil.copy(ROOT / ".agents/hooks" / name, folder)
            Path(folder, "guard.py").write_text("raise SyntaxError('simulated')\n")
            payload = {"tool_name": "Bash", "tool_input": {"command": "ls"}, "cwd": cwd}
            self.assertEqual(self.decision(payload, guard=Path(folder, "guard.sh")), "ask")

    def test_no_rule_asks(self):
        # Every rule denies a call or lets it through (owner, 2026-10-26): ASK appears only where main reports a
        # guard that failed, so a rule that asks again cannot slip in.
        tree = ast.parse((ROOT / ".agents/hooks/guard.py").read_text())
        for node in tree.body:
            if isinstance(node, ast.FunctionDef) and node.name == "main":
                continue
            if isinstance(node, ast.Assign) and any(isinstance(name, ast.Name) and name.id == "ASK"
                                                    for target in node.targets for name in ast.walk(target)):
                continue  # DENY, ASK = "deny", "ask"
            asks = sorted({child.lineno for child in ast.walk(node)
                           if (isinstance(child, ast.Name) and child.id == "ASK")
                           or (isinstance(child, ast.Constant) and child.value == "ask")})
            self.assertFalse(asks, f"guard.py asks outside main, at lines {asks}")


def guarded_tools():
    """The tool names guard.decide branches on, read from its source, so a tool the guard learns to check needs
    wiring too."""
    tree = ast.parse((ROOT / ".agents/hooks/guard.py").read_text())
    decide = next(node for node in ast.walk(tree) if isinstance(node, ast.FunctionDef) and node.name == "decide")
    names = set()
    for node in ast.walk(decide):
        if isinstance(node, ast.Compare) and isinstance(node.left, ast.Name) and node.left.id == "tool":
            for right in node.comparators:
                items = right.elts if isinstance(right, (ast.Set, ast.Tuple, ast.List)) else [right]
                names.update(item.value for item in items if isinstance(item, ast.Constant) and isinstance(item.value, str))
    return names


def agent_mcp_servers():
    """The MCP servers project agents start from their front matter, which .mcp.json does not list: the kit renders
    explorer and explorer-deep with CodeGraph's (ADR-CLARIFY-2026-11-04-001)."""
    names = set()
    for path in sorted((ROOT / ".claude/agents").glob("*.md")):
        front = path.read_text().split("\n---", 1)[0]
        block = re.search(r"^mcpServers:\n((?:[ \t]+.*\n?)*)", front, re.M)
        if block:
            names.update(re.findall(r"^  - ([\w-]+):", block.group(1), re.M))
    return names


class HookWiringTests(unittest.TestCase):
    """The guard decides nothing unless the settings send it the call: a moved script, a narrowed matcher or
    turned-off hooks would let every call through unchecked. MCP tools never reach the hook, so the settings deny
    by name the ones that write, move or delete files or run code."""

    def test_settings_send_every_guarded_tool_to_the_guard(self):
        settings = json.loads((ROOT / ".claude/settings.json").read_text())
        self.assertFalse(settings.get("disableAllHooks", False), "hooks are turned off")
        script = "$CLAUDE_PROJECT_DIR/.agents/hooks/guard.sh"
        matchers = [entry.get("matcher", "") for entry in settings.get("hooks", {}).get("PreToolUse", [])
                    if any(hook.get("type") == "command" and script in hook.get("command", "")
                           for hook in entry.get("hooks", []))]
        self.assertTrue(matchers, f"no PreToolUse hook runs {script}")
        self.assertTrue(GUARD.is_file(), f"{GUARD} is missing")
        tools = guarded_tools()
        # An empty read of guard.py would let every check below pass.
        self.assertTrue({"Bash", "Edit", "Write", "Read", "Grep"} <= tools, f"guard.decide branches not found: {tools}")
        for tool in sorted(tools):
            with self.subTest(tool=tool):
                # Exact names and regexes, as Claude Code matches them; "" and "*" match every tool.
                self.assertTrue(any(matcher in ("", "*") or re.fullmatch(matcher, tool) for matcher in matchers),
                                f"{tool} never reaches guard.sh")

    def test_mcp_tools_that_write_or_run_code_are_denied(self):
        settings = json.loads((ROOT / ".claude/settings.json").read_text())
        servers = set(json.loads((ROOT / ".mcp.json").read_text()).get("mcpServers", {})) | agent_mcp_servers()
        permissions = settings.get("permissions", {})
        tiers = {tier: permissions.get(tier, []) for tier in ("allow", "ask", "deny")}
        rules = [rule for tier in tiers.values() for rule in tier]
        self.assertEqual(len(rules), len(set(rules)), "a rule sits in two tiers or twice in one")
        for rule in rules:
            if rule.startswith("mcp__"):
                with self.subTest(rule=rule):
                    self.assertIn(rule.split("__")[1], servers,
                                  "a rule names a server that neither .mcp.json nor a project agent starts")
        for server in sorted(servers):
            with self.subTest(server=server):
                self.assertTrue([rule for rule in rules if rule == f"mcp__{server}" or rule.startswith(f"mcp__{server}__")],
                                f"no rule names {server} or one of its tools")
        # The owner runs Xcode's tools without being asked (2026-10-26), except those that write, move or delete
        # files, change the project, its settings, entitlements, Info.plist or string catalogs, synthesize input or
        # run code: the guard never sees them, so they stay denied by name, whatever allows the server.
        for tool in ("XcodeWrite", "XcodeUpdate", "XcodeRM", "XcodeMV", "XcodeMakeDir", "RunCodeSnippet",
                     "InvokeDebuggerCommand", "AddEntitlement", "AddInfoPlist", "UpdateTargetBuildSetting",
                     "UpdateFileCompilerFlags", "XcodeNewProject", "XcodeNewTarget", "StringCatalogEdit",
                     "DeviceInteractionSynthesize"):
            with self.subTest(tool=tool):
                self.assertIn(f"mcp__xcode__{tool}", tiers["deny"])
        self.assertFalse([rule for rule in tiers["ask"] if rule.startswith("mcp__xcode")], "an Xcode tool still asks")

if __name__ == "__main__":
    unittest.main(verbosity=1)
