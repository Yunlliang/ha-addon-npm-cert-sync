#!/usr/bin/env bash
set -Eeuo pipefail

OPTIONS_FILE="/data/options.json"
DST="/ssl"
BACKUP_ROOT="/ssl/npm_cert_sync_backups"
STATE="/data/last_fingerprint"
LOG_TAG="[npm-cert-sync]"

log() {
  echo "$(date -Iseconds) ${LOG_TAG} $*"
}

read_opt() {
  local key="$1"
  local default_val="${2:-}"
  if [[ -r "$OPTIONS_FILE" ]]; then
    local val
    val="$(jq -r --arg k "$key" 'if has($k) and .[$k] != null then .[$k] else empty end' "$OPTIONS_FILE" 2>/dev/null || true)"
    if [[ -n "$val" ]]; then
      printf '%s' "$val"
      return 0
    fi
  fi
  printf '%s' "$default_val"
}

DOMAIN="$(read_opt domain "")"
NPM_SLUG="$(read_opt npm_slug "a0d7b954_nginxproxymanager")"
CERT_SUBDIR="$(read_opt cert_subdir "")"
INTERVAL_MINUTES="$(read_opt interval_minutes "60")"
MIN_VALID_HOURS="$(read_opt min_valid_hours "24")"
BACKUP_KEEP_COUNT="$(read_opt backup_keep_count "5")"
WATCH_CHANGES="$(read_opt watch_changes "true")"
WEBHOOK_ID="$(read_opt webhook_id "")"

[[ "$INTERVAL_MINUTES" =~ ^[0-9]+$ ]] || INTERVAL_MINUTES=60
(( INTERVAL_MINUTES >= 5 )) || INTERVAL_MINUTES=5

[[ "$MIN_VALID_HOURS" =~ ^[0-9]+$ ]] || MIN_VALID_HOURS=24
(( MIN_VALID_HOURS >= 1 )) || MIN_VALID_HOURS=1

[[ "$BACKUP_KEEP_COUNT" =~ ^[0-9]+$ ]] || BACKUP_KEEP_COUNT=5
(( BACKUP_KEEP_COUNT >= 0 )) || BACKUP_KEEP_COUNT=0

MIN_VALID_SECONDS=$((MIN_VALID_HOURS * 3600))

resolve_live_dir() {
  if [[ -d "/app_configs/${NPM_SLUG}/letsencrypt/live" ]]; then
    printf '%s' "/app_configs/${NPM_SLUG}/letsencrypt/live"
  elif [[ -d "/addon_configs/${NPM_SLUG}/letsencrypt/live" ]]; then
    printf '%s' "/addon_configs/${NPM_SLUG}/letsencrypt/live"
  else
    printf '%s' "/app_configs/${NPM_SLUG}/letsencrypt/live"
  fi
}

validate_pair() {
  local cert="$1"
  local key="$2"
  local quiet="${3:-false}"

  if [[ ! -r "$cert" || ! -r "$key" ]]; then
    [[ "$quiet" == "true" ]] || log "ERROR: certificate or private key is not readable: $cert"
    return 1
  fi

  if [[ -n "$DOMAIN" ]]; then
    if ! openssl x509 -in "$cert" -noout -checkhost "$DOMAIN" >/dev/null 2>&1; then
      [[ "$quiet" == "true" ]] || log "ERROR: certificate does not cover domain '${DOMAIN}': $cert"
      return 1
    fi
  fi

  if ! openssl x509 -in "$cert" -noout -checkend "$MIN_VALID_SECONDS" >/dev/null 2>&1; then
    [[ "$quiet" == "true" ]] || log "ERROR: certificate is expired or expires within ${MIN_VALID_HOURS}h: $cert"
    return 1
  fi

  local cert_hash key_hash
  cert_hash="$(openssl x509 -in "$cert" -pubkey -noout 2>/dev/null | openssl pkey -pubin -outform DER 2>/dev/null | sha256sum | awk '{print $1}')"
  key_hash="$(openssl pkey -in "$key" -pubout -outform DER 2>/dev/null | sha256sum | awk '{print $1}')"
  if [[ -z "$cert_hash" || "$cert_hash" != "$key_hash" ]]; then
    [[ "$quiet" == "true" ]] || log "ERROR: certificate and private key do not match: $cert"
    return 1
  fi

  return 0
}

find_cert_dir() {
  local live_dir="$1"

  if [[ -n "$CERT_SUBDIR" ]]; then
    local explicit_dir="${live_dir}/${CERT_SUBDIR}"
    if validate_pair "${explicit_dir}/fullchain.pem" "${explicit_dir}/privkey.pem" false; then
      printf '%s' "$explicit_dir"
      return 0
    fi
    return 1
  fi

  if [[ ! -d "$live_dir" ]]; then
    log "ERROR: NPM live certificate directory not found: $live_dir"
    return 1
  fi

  local best_dir=""
  local best_expiry=0
  local candidate dir_path cert_file key_file enddate_str expiry_ts

  for dir_path in "${live_dir}"/*; do
    [[ -d "$dir_path" ]] || continue
    cert_file="${dir_path}/fullchain.pem"
    key_file="${dir_path}/privkey.pem"
    if ! validate_pair "$cert_file" "$key_file" true; then
      continue
    fi
    enddate_str="$(openssl x509 -in "$cert_file" -noout -enddate 2>/dev/null | cut -d= -f2 || true)"
    expiry_ts="$(date -d "$enddate_str" +%s 2>/dev/null || echo 0)"
    if (( expiry_ts > best_expiry )); then
      best_expiry="$expiry_ts"
      best_dir="$dir_path"
    fi
  done

  if [[ -z "$best_dir" ]]; then
    if [[ -n "$DOMAIN" ]]; then
      log "ERROR: no valid certificate found in ${live_dir} covering '${DOMAIN}' with >${MIN_VALID_HOURS}h validity"
    else
      log "ERROR: no valid certificate found in ${live_dir} with >${MIN_VALID_HOURS}h validity"
    fi
    return 1
  fi

  printf '%s' "$best_dir"
  return 0
}

backup_existing_certs() {
  (( BACKUP_KEEP_COUNT > 0 )) || return 0
  [[ -e "${DST}/fullchain.pem" || -e "${DST}/privkey.pem" ]] || return 0

  local ts backup_dir
  ts="$(date +%Y%m%d-%H%M%S)"
  backup_dir="${BACKUP_ROOT}/${ts}"
  mkdir -p "$backup_dir"

  if [[ -e "${DST}/fullchain.pem" ]]; then
    cp -p "${DST}/fullchain.pem" "${backup_dir}/fullchain.pem"
  fi
  if [[ -e "${DST}/privkey.pem" ]]; then
    cp -p "${DST}/privkey.pem" "${backup_dir}/privkey.pem"
  fi
  log "Backed up previous certificate to ${backup_dir}"

  # Rotate older backups, keeping only the newest BACKUP_KEEP_COUNT directories.
  local existing_backups=()
  while IFS= read -r entry; do
    [[ -n "$entry" ]] && existing_backups+=("$entry")
  done < <(find "$BACKUP_ROOT" -mindepth 1 -maxdepth 1 -type d | sort)

  local total="${#existing_backups[@]}"
  if (( total > BACKUP_KEEP_COUNT )); then
    local remove_count=$((total - BACKUP_KEEP_COUNT))
    local i
    for (( i = 0; i < remove_count; i++ )); do
      rm -rf "${existing_backups[$i]}"
      log "Removed old backup: ${existing_backups[$i]}"
    done
  fi
}

sync_once() {
  local live_dir src_dir
  live_dir="$(resolve_live_dir)"
  if ! src_dir="$(find_cert_dir "$live_dir")"; then
    return 1
  fi

  local cert="${src_dir}/fullchain.pem"
  local key="${src_dir}/privkey.pem"
  local fingerprint dest_hash=""

  fingerprint="$(openssl x509 -in "$cert" -outform DER | sha256sum | awk '{print $1}')"
  if [[ -r "${DST}/fullchain.pem" ]]; then
    dest_hash="$(openssl x509 -in "${DST}/fullchain.pem" -outform DER 2>/dev/null | sha256sum | awk '{print $1}' || true)"
  fi

  if [[ "$fingerprint" == "$dest_hash" ]]; then
    printf '%s\n' "$fingerprint" > "$STATE"
    log "No certificate change (source=${src_dir}); no restart required"
    return 0
  fi

  local tmp_cert="${DST}/.fullchain.pem.new"
  local tmp_key="${DST}/.privkey.pem.new"

  cp -L "$cert" "$tmp_cert"
  cp -L "$key" "$tmp_key"
  chmod 644 "$tmp_cert"
  chmod 600 "$tmp_key"

  if ! validate_pair "$tmp_cert" "$tmp_key" false; then
    rm -f "$tmp_cert" "$tmp_key"
    log "ERROR: staged certificate/key validation failed; live files untouched"
    return 1
  fi

  backup_existing_certs

  mv -f "$tmp_cert" "${DST}/fullchain.pem"
  mv -f "$tmp_key" "${DST}/privkey.pem"

  printf '%s\n' "$fingerprint" > "$STATE"
  local expiry
  expiry="$(openssl x509 -in "${DST}/fullchain.pem" -noout -enddate | cut -d= -f2)"
  log "Certificate synchronized from ${src_dir}. Expiry: ${expiry}"

  if [[ -z "$WEBHOOK_ID" || "$WEBHOOK_ID" == "REPLACE_WITH_A_LONG_RANDOM_WEBHOOK_ID" ]]; then
    log "INFO: webhook_id is not configured; certificate synced without calling webhook"
    return 0
  fi

  if curl --fail --silent --show-error --max-time 15 \
      -X POST "http://homeassistant:8123/api/webhook/${WEBHOOK_ID}" >/dev/null; then
    log "Restart webhook delivered to Home Assistant"
  else
    log "ERROR: certificate synced, but restart webhook failed; check Home Assistant automation"
    return 1
  fi
}

LIVE_DIR="$(resolve_live_dir)"
log "Started. live_dir=${LIVE_DIR}; cert_subdir=${CERT_SUBDIR:-auto}; domain=${DOMAIN:-any}; interval=${INTERVAL_MINUTES}m; watch=${WATCH_CHANGES}; keep_backups=${BACKUP_KEEP_COUNT}"

while true; do
  sync_once || true
  LIVE_DIR="$(resolve_live_dir)"
  if [[ "$WATCH_CHANGES" == "true" && -d "$LIVE_DIR" ]]; then
    if inotifywait -q -r -t "$((INTERVAL_MINUTES * 60))" -e close_write,moved_to,create,attrib "$LIVE_DIR" >/dev/null 2>&1; then
      log "Detected file change in ${LIVE_DIR}; waiting 3s before syncing"
      sleep 3
    fi
  else
    sleep "$((INTERVAL_MINUTES * 60))"
  fi
done
