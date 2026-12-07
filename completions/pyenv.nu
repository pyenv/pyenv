def "nu-complete pyenv" [context: string] {
  let words = ($context | str trim --left | split row --regex '\s+')
  if ($words | length) <= 2 {
    ^pyenv commands | lines
  } else {
    ^pyenv completions ...($words | skip 1 | drop 1) | lines
  }
}
