#!/usr/bin/env bash
set -euo pipefail
umask 077
export AGENTIC_LIB_DIR="${AGENTIC_LIB_DIR:-/usr/local/lib/agentic}"
# shellcheck source=scripts/lib/common.sh
source "${AGENTIC_LIB_DIR}/lib/common.sh"
load_agentic_config

SKILLS_DIR="${AGENTIC_USER_DATA_DIR}/skills/coderabbitai"

discover_skills() {
  local root="${SKILLS_DIR}/skills" md
  [[ -d "$root" ]] || root="$SKILLS_DIR"
  [[ -d "$root" ]] || return 0
  while IFS= read -r md; do dirname "$md"; done < <(find "$root" -maxdepth 4 -type f -name 'SKILL.md' | sort)
}

install_or_update() {
  require_user "$AGENTIC_DEV_USER"
  command -v git >/dev/null 2>&1 || { log_err "git required."; return 1; }
  local ref="${AGENTIC_TARGET_VERSION:-$CODERABBIT_SKILLS_REF}" count resolved_rev
  if [[ ! "$ref" =~ ^[A-Za-z0-9][A-Za-z0-9._/-]*$ || "$ref" == *".."* ]]; then
    log_err "Unsafe CODERABBIT_SKILLS_REF '${ref}'."; return 1
  fi
  mkdir -p "$(dirname "$SKILLS_DIR")"
  acquire_lock "$(dirname "$SKILLS_DIR")/coderabbit-skills.lock"
  if [[ ! -d "${SKILLS_DIR}/.git" ]]; then git clone --no-checkout "$CODERABBIT_SKILLS_REPO" "$SKILLS_DIR"
  else git -C "$SKILLS_DIR" remote set-url origin "$CODERABBIT_SKILLS_REPO"; git -C "$SKILLS_DIR" fetch --tags --force origin; fi
  if git -C "$SKILLS_DIR" show-ref --verify --quiet "refs/tags/${ref}"; then
    git -C "$SKILLS_DIR" checkout --force --detach "refs/tags/${ref}"
    resolved_rev="$ref"
  elif git -C "$SKILLS_DIR" show-ref --verify --quiet "refs/remotes/origin/${ref}"; then
    git -C "$SKILLS_DIR" checkout --force --detach "refs/remotes/origin/${ref}"
    resolved_rev="$(git -C "$SKILLS_DIR" rev-parse --verify HEAD)"
  elif git -C "$SKILLS_DIR" checkout --force --detach "$ref" 2>/dev/null; then
    resolved_rev="$(git -C "$SKILLS_DIR" rev-parse --verify HEAD)"
  else
    git -C "$SKILLS_DIR" fetch --depth 1 origin "$ref"
    git -C "$SKILLS_DIR" checkout --force --detach FETCH_HEAD
    resolved_rev="$(git -C "$SKILLS_DIR" rev-parse --verify HEAD)"
  fi
  count="$(discover_skills | wc -l | tr -d '[:space:]')"
  [[ "$count" -gt 0 ]] || { log_err "No SKILL.md found at ref '${ref}'."; return 1; }
  record_component_version "coderabbit-skills" "$resolved_rev"
  log_info "CodeRabbit Skills (${ref} @ ${resolved_rev}) ready (${count} skills)."
}

case "${1:-}" in
  install | update) install_or_update ;;
  remove) require_user "$AGENTIC_DEV_USER"; rm -rf -- "$SKILLS_DIR" ;;
  health) [[ -d "$SKILLS_DIR" ]] && [[ "$(discover_skills | wc -l | tr -d '[:space:]')" -gt 0 ]] ;;
  list) discover_skills ;;
  version) [[ -d "${SKILLS_DIR}/.git" ]] && git -C "$SKILLS_DIR" describe --tags --always 2>/dev/null || true ;;
  *) log_err "Usage: $0 <install|update|remove|health|list|version>"; exit 1 ;;
esac
