---
name: git-commits
description: Write or revise Git commit messages following this repository's conventions. Use when creating commits, amending commits, or suggesting commit messages.
---

# Git commit messages

- Use short, imperative sentences in sentence case
- Do not use Conventional Commits prefixes (`feat:`, `fix:`, `chore:`, `docs:`)
- Omit trailing full stops from the subject and body
- Lead with the outcome rather than the files changed
- Skip the body when the subject is sufficient
- Include a body only to explain why the change was necessary

## Examples

Preferred:

```
Enable the Plex widget on the homepage dashboard
```

Avoid:

```
feat: add homepage widgets
Updated kubernetes/apps/homepage/release.yaml to enable plex.
```

Preferred:

```
Pin Helios to Talos v1.13.9 and migrate node network off machine.network
```

## Version updates

Follow these subject formats:

- Dependencies: `Update dependency <name> to v<version>`
- GitHub Actions: `Update <name> action to v<version>`
- Container images: `Update <name> Docker tag to v<version>`
- Helm releases: `Update Helm release <name> to v<version>`
