[credential]
  helper = osxkeychain
[commit]
  gpgsign = true
[core]
  pager = delta
[delta]
  navigate = true
  side-by-side = true
[interactive]
  diffFilter = delta --color-only
[merge]
  conflictstyle = diff3
[credential "https://ghe.io"]
  helper =
  helper = !/opt/homebrew/bin/gh auth git-credential
