# Nushell 0.116 and later pass the completion inputs by name: `place.command` holds the
# tokens of the command being completed. Older versions pass the text of that command up to
# the cursor as the first argument and the cursor position as the second.
def "nu-complete pyenv" [buffer: string, place?: any] {
  let words = if ($place | describe | str starts-with "record") {
    $place.command
  } else {
    $buffer | str trim --left | split row --regex '\s+'
  }
  if ($words | length) <= 2 {
    ^pyenv commands | lines
  } else {
    ^pyenv completions ...($words | skip 1 | drop 1) | lines
  }
}
