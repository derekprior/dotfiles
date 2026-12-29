[credential "https://github.com"]
  helper = !gh auth git-credential
[core]
  pager = delta
[delta]
  navigate = true
  side-by-side = true
[interactive]
  diffFilter = delta --color-only
[merge]
  conflictstyle = diff3
