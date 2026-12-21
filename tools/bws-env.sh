# bws-env.sh — load the Bitwarden Secrets Manager machine token for
# scripts that shell out to `bws` (sandbox backup family, fleet secrets).
# Recreated 2026-11-30 (lane 0212-V, code#16304): the file had gone
# missing on this seat, so every backup script that sources it silently
# ran with an empty BWS_ACCESS_TOKEN and restic got no R2 credentials.
# The token itself lives only in ~/.config/bitwarden/access-token.
if [ -z "${BWS_ACCESS_TOKEN:-}" ] && [ -f "$HOME/.config/bitwarden/access-token" ]; then
  BWS_ACCESS_TOKEN="$(cat "$HOME/.config/bitwarden/access-token")"
  export BWS_ACCESS_TOKEN
fi
