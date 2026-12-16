@AGENTS.md

## This copy: the exoticallisticsm fork

This clone works from a fork. The rules in AGENTS.md still apply in full; this part only says where things live.

- `origin` is the fork, https://github.com/exoticallisticsm/rustyfiles (push here).
- `upstream` is the real repository, https://github.com/gelenmedya/rustyfiles (never push here; changes go to it as pull
  requests from the fork).
- Commits are made as Salieu Sesay <exoticallisticsm19@gmail.com>.

Bringing the fork's `main` up to date with the real repository before starting work (AGENTS.md, "Before you write anything"):

```
git fetch upstream main
git switch main && git merge upstream/main && git push origin main
```

The fork's `main` carries this file's commit on top of the real repository, so the sync is a merge, not a fast-forward.
If it reports a conflict anywhere but this file, stop and ask before resolving it. Never rebase or force-push `main`.

Work for a pull request goes on a branch made from `upstream/main`, not from the fork's `main`:

```
git switch -c <branch> upstream/main
git push -u origin <branch>
gh pr create --repo gelenmedya/rustyfiles --base main --head exoticallisticsm:<branch>
```

This file differs from the real repository's (which holds only the first line). Keep it out of pull requests: a branch made
from `upstream/main` does not carry it.
