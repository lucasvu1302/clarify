---
id: ADR-CLARIFY-2026-12-01-001
status: accepted
date: 2026-12-01
decision-makers: [owner]
scope: ["Clarify/**", "ClarifyKit/**", "scripts/showcase_videos.sh", "scripts/check_release_scripts.py", "README.md", "docs/**", "decisions/**", "DECISIONS.md", "CHANGELOG.md", "AGENTS.md", ".agents/**"]
supersedes: []
superseded-by:
refs: ["owner option card 2026-12-01: 'Đổi hết, cả code (Recommended)'", "owner option card 2026-12-01: 'Bỏ “New”' (SPEC-CLARIFY-2026-12-01-002)", "owner option card 2026-12-01: 'Gộp vào develop trước (Recommended)'", "owner option card 2026-12-01: 'Đổi sang tên mới (Recommended)'", "owner option card 2026-12-01: 'Bộ A: tả đúng việc (Recommended)'", "owner option card 2026-12-01: 'Đổi tên nhóm đặc trưng (Recommended)'", SPEC-CLARIFY-2026-12-01-001, ADR-CLARIFY-2026-10-24-002, ADR-CLARIFY-2026-10-25-001, ADR-CLARIFY-2026-10-26-004, ADR-CLARIFY-2026-11-26-002, ADR-CLARIFY-2026-11-30-005]
---

# Clarify's modules and groups carry names of its own

## Rule

Clarify's ten modules are Checkup, Junk Sweep, Security, Upkeep, Apps, File Review, Storage Map, Cloud Files, Quick Tools and Live Monitor, in Vietnamese Kiểm tra tổng thể, Dọn rác, Bảo mật, Bảo trì, Ứng dụng, Rà soát tệp, Bản đồ dung lượng, Tệp đám mây, Công cụ nhanh and Theo dõi trực tiếp, in the interface, the code, the deep links, the site's paths and the docs. No module, group or line of copy that Clarify ships repeats another app's, and `ProductNameTests` keeps the replaced names out.

## Context

ADR-CLARIFY-2026-10-25-001 ported a prototype whose module names, group names, copy and asset names came from another commercial Mac cleaner, and asked for names and design of Clarify's own, under a record of their own, before any public build. ADR-CLARIFY-2026-11-26-002 redid the design. On 2026-11-30 the owner chose to rename in a task of its own before any push, tag or public repository (SPEC-CLARIFY-2026-11-30-007), and ADR-CLARIFY-2026-11-30-005 holds every tag until Clarify's names are its own. On 2026-12-01 a check of the other app's own feature pages found all ten module names there, with most of the group names below.

## Decision

- **Modules** (owner, option card "Bộ A"): names that say what each module does, with neither of the other app's "My …" and "Smart …" patterns.

  | Before | English | Vietnamese |
  | :--- | :--- | :--- |
  | Smart Care | Checkup | Kiểm tra tổng thể |
  | Cleanup | Junk Sweep | Dọn rác |
  | Protection | Security | Bảo mật |
  | Performance | Upkeep | Bảo trì |
  | Applications | Apps | Ứng dụng |
  | My Clutter | File Review | Rà soát tệp |
  | Space Lens | Storage Map | Bản đồ dung lượng |
  | Cloud Cleanup | Cloud Files | Tệp đám mây |
  | My Tools | Quick Tools | Công cụ nhanh |
  | My Activity | Live Monitor | Theo dõi trực tiếp |

- **Groups** (owner, option card): the groups the other app names change; plain descriptions and macOS's own terms stay (Login Items, Background Items, Extensions, Privacy, Downloads, Duplicates, Uninstaller, Updater, Leftovers, Installers, Maintenance Tasks, the cache and log categories).

  | Before | English | Vietnamese |
  | :--- | :--- | :--- |
  | System Junk | Junk Files | Tệp rác |
  | AI Clutter | AI Files | Tệp AI |
  | AI Junk Files, AI Junk Files & Models | AI Caches & Models | Bộ đệm và mô hình AI |
  | Trash Bins | Trash Folders | Các thùng rác |
  | Xcode Junk | Xcode Data | Dữ liệu Xcode |
  | Large & Old Files | Large Unopened Files | Tệp lớn lâu chưa mở |
  | Similar Images | Look-alike Photos | Ảnh gần giống |
  | Malware Removal | Threat Check | Kiểm tra mối đe dọa |
  | Duplicate Finder | Duplicates | Tệp trùng lặp |
  | Mac Health | Mac Status | Trạng thái Mac |
  | Assistant (recommendations) | Suggestions | Gợi ý |
  | Clarify Menu | Menu Bar | Thanh menu |
  | Fresh … Found | … Found | Tìm thấy … |

- **Copy**: every intro, tool description and headline written after the other app is rewritten to say what Clarify measures or moves, with no claim about speed or health ("You have %@ files to sort through." is "%@ files to review"). The English of the renamed names and the rewritten copy is Clarify's own, so ADR-CLARIFY-2026-10-26-004's clause that the English is the prototype's text no longer holds for these strings; each key still equals its English.
- **Code**: the distinctive names leave every identifier, file, folder, string and comment. The four generic words change where they name a module: the Presentation screens, their views and their suites, the section, deep link, theme, pillar and Settings module cases, the feature folders, the snapshot scenes and the clip slugs. Domain and Data keep the names of what they handle (`ApplicationsService`, `ApplicationsManaging`, `PerformanceMaintaining`, `ProtectionAuditSnapshot`, `PerformanceAuditSummary`). Comments no longer name the other app's internal types.
- **Deep links**: `clarify://checkup`, `junk-sweep` or `junk`, `security`, `upkeep`, `apps`, `file-review`, `storage-map`, `cloud-files` or `cloud`, `quick-tools` or `tools`, and `live-monitor` or `monitor`; the routes that name no module stay. The earlier module routes are gone without aliases, since no public build shipped them.
- **Settings**: Checkup's choice of modules is saved under `clarify.settings.checkupPillars` with `junkSweep`, `security`, `upkeep`, `apps` and `fileReview`; the recommendations switch under `clarify.settings.showSuggestions`; the ignore list's renamed categories are Junk Files, Threat Check, AI Files and Look-alike Photos. Values saved under the earlier names are not read, and no migration exists: the owner's Mac held none.
- **Site and media**: the site's feature pages take the slugs `checkup`, `junk-sweep`, `security`, `upkeep`, `storage-map`, `apps`, `file-review`, `cloud-files` and `monitor-tools`, each earlier path redirects to its new one, and the showcase clips, their posters and the README pictures are rendered again under the new names.
- **Records and changelog**: earlier records, `DECISIONS.md` and `CHANGELOG.md` use the new names, with their IDs and meaning unchanged; the table above is the one place that keeps the replaced names.
- **Guard**: `ProductNameTests`, part of `make test`, scans the sources, tests, catalogs, Info.plist, project, scripts, workflows, agent files and Markdown for the replaced names and phrases in any case or separator style, and checks that the earlier routes open nothing. This record, that suite and IconCatalogTests' list of retired prototype tokens are the only files that may name them.

## Rejected alternatives

- Set B (Clarity Check, Clean Sweep, Shield, Upkeep, App Manager, Declutter, Disk Map, Cloud Space, Tool Shelf, Vitals): the owner chose names that say what each module does, and several of these could not be cleared of other utilities' use.
- Keeping Cleanup, Protection, Performance and Applications: in the other app's sidebar order they still read as a copy.
- Renaming only what users see: the public code would keep the other app's names.
- Keeping the earlier routes as aliases: no public build shipped them, and the aliases would keep the replaced names in the code.
- Migrating saved settings: nothing was saved under the earlier names on the owner's Mac, and a legacy table would keep them in the code.

## Consequences

- ADR-CLARIFY-2026-10-25-001's clause on names is settled; ADR-CLARIFY-2026-11-26-002 settled its clause on design. ADR-CLARIFY-2026-11-30-005's condition that no tag is pushed before Clarify's names are its own is met.
- ADR-CLARIFY-2026-10-26-004's prototype-English clause no longer holds for the renamed strings and the rewritten copy.
- A link or shortcut that uses an earlier module route opens nothing, and a selection of modules or a recommendations switch saved under an earlier name falls back to its default. A path saved in the ignore list under an earlier list name still keeps its items out of the scans, but no list shows it until Clear All Ignore Lists removes it.
- A new module, group or line of copy picks a name of Clarify's own; `ProductNameTests` fails when a replaced name or phrase returns.

## Amendments

- 2026-12-01: the row for "Fresh … Found" first read "New … Found" (Vietnamese "… mới"). File Review's two cards list every duplicate or look-alike group when none is recent, so "New" was not always true, and the owner dropped it (option card "Bỏ “New”", SPEC-CLARIFY-2026-12-01-002): the cards read "%@ Duplicates Found" and "%@ Look-alike Photos Found", in Vietnamese "Tìm thấy %@ tệp trùng lặp" and "Tìm thấy %@ ảnh gần giống".

## Confirmation

`ProductNameTests` and `StringCatalogTests` pass, `make check`, `make build`, `make snapshots` and `make snapshots-vi` pass, and the site's `make check` passes with the redirects in its built pages.

## Revisit when

A module or group is added or renamed, or a check finds that another utility uses one of these names.
