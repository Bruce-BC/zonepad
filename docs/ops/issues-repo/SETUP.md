# Setting up `Bruce-BC/zonepad-issues` (maintainer notes — do not copy into the public repo)

- Source: spec §21.5 (ZP-74) and §21.6 (ZP-75)
- Status: kit ready; **the repository does not exist yet**. Creating a public repository is an external action — the user decides and creates it (lane O does not).

## Drop-in map

| This folder | Public repo path |
|---|---|
| `README.md` | `README.md` |
| `ISSUE_TEMPLATE/bug_report.yml` | `.github/ISSUE_TEMPLATE/bug_report.yml` |
| `ISSUE_TEMPLATE/feature_request.yml` | `.github/ISSUE_TEMPLATE/feature_request.yml` |
| `ISSUE_TEMPLATE/config.yml` | `.github/ISSUE_TEMPLATE/config.yml` |
| `SETUP.md` (this file) | not copied |

## Steps (user, after deciding to create it)

1. Fill every `TODO(user)` (site URL, manual URL, Polar portal URL) in `README.md` and `ISSUE_TEMPLATE/config.yml`
2. `gh repo create Bruce-BC/zonepad-issues --public --description "zonepad bug reports and feature requests"` — user runs this
3. Copy files by the map above, commit, push
4. Repository settings: Issues on · Wiki, Projects, Discussions off · no code
5. Labels:

| Label | Use |
|---|---|
| `bug` | set by the Bug report form |
| `enhancement` | set by the Feature request form |
| `needs-repro` | set by the form; remove once reproduced |
| `duplicate` | closed in favour of the oldest issue with the same code |
| `area:permission` | ZE1xx |
| `area:input` | ZE2xx |
| `area:placement` | ZE3xx |
| `area:settings` | ZE4xx |
| `area:overlay` | ZE5xx |
| `area:license` | ZE6xx |
| `area:cli` | ZE7xx |
| `area:crash` | ZE9xx |

```sh
for l in needs-repro area:permission area:input area:placement area:settings area:overlay area:license area:cli area:crash; do
  gh label create "$l" --repo Bruce-BC/zonepad-issues
done
```

## Prefilled "Report a bug…" link (app side, §21.5)

The app opens a new-issue URL with the form fields prefilled by field id:

```
https://github.com/Bruce-BC/zonepad-issues/issues/new?template=bug_report.yml&title=%5BZE301%5D%20&error_code=ZE301&build=f8858bf&macos=26.1
```

- Field ids the app may fill: `error_code`, `build`, `macos`, `monitors`. Keep these ids stable — renaming one breaks the app's link.
- The zip cannot be attached by URL; the user drags it in.

## Handling (§21.6)

- New issue → add an `area:*` label from the error code → try to reproduce → remove `needs-repro`
- Reproduced → add a spec item (`ZP-NN`) and a test in the private source repo → fix → link the fix commit or release in the issue → close
- Same error code and symptom as an older issue → label `duplicate`, link, close
- Internal bugs found during development go to the private source repo, not here; post only "reproduced / fixed in <version>" here
