#!/usr/bin/env bash
# create-droplet.sh — Create a DigitalOcean droplet via the v2 API
# -----------------------------------------------------------------
# Usage:
#   ./create-droplet.sh [OPTIONS]
#
# Options:
#   -n, --name       Droplet name          (required)
#   -r, --region     Region slug           (default: lon1)
#   -s, --size       Size slug             (default: s-1vcpu-1gb)
#   -i, --image      Image slug            (default: ubuntu-24-04-x64)
#   -k, --ssh-key    SSH key ID            (required)
#   -u, --user-data  Path to cloud-init file (default: cloud-init.yaml)
#   -t, --token            DO API token            (overrides $DIGITALOCEAN_TOKEN env var)
#   -m, --monitoring       Enable DO monitoring     (default: false)
#   -du, --droplet-user    Non-root username        (default: deploy)
#   -dk, --droplet-pub-key Public key string        (required)
#   -sp, --ssh-port        SSH port                 (default: 22)
#   -h, --help             Show this help message
#
# Examples:
#   export DIGITALOCEAN_TOKEN=dop_v1_xxx
#   ./create-droplet.sh --name my-droplet --ssh-key 12345678
#   ./create-droplet.sh --name my-droplet --ssh-key 12345678 --region nyc1 --size s-2vcpu-2gb
# -----------------------------------------------------------------

set -euo pipefail

# ── Defaults ──────────────────────────────────────────────────────
NAME=""
REGION="lon1"
SIZE="s-1vcpu-1gb"
IMAGE="ubuntu-24-04-x64"
SSH_KEY=""
USER_DATA_FILE="cloud-init.yaml"
TOKEN="${DIGITALOCEAN_TOKEN:-}"
MONITORING="false"
DROPLET_USER="deploy"
DROPLET_PUBLIC_KEY=""
SSH_PORT="22"

# ── Colours ───────────────────────────────────────────────────────
RED='\033[0;31m'
GREEN='\033[0;32m'
YELLOW='\033[1;33m'
NC='\033[0m' # No colour

# ── Helpers ───────────────────────────────────────────────────────
usage() {
  grep '^#' "$0" | grep -v '#!/' | sed 's/^# \?//'
  exit 0
}

error() {
  echo -e "${RED}Error:${NC} $1" >&2
  exit 1
}

info() {
  echo -e "${YELLOW}→${NC} $1"
}

success() {
  echo -e "${GREEN}✓${NC} $1"
}

# ── Argument parsing ──────────────────────────────────────────────
while [[ $# -gt 0 ]]; do
  case "$1" in
    -n|--name)       NAME="$2";           shift 2 ;;
    -r|--region)     REGION="$2";         shift 2 ;;
    -s|--size)       SIZE="$2";           shift 2 ;;
    -i|--image)      IMAGE="$2";          shift 2 ;;
    -k|--ssh-key)    SSH_KEY="$2";        shift 2 ;;
    -u|--user-data)  USER_DATA_FILE="$2"; shift 2 ;;
    -t|--token)      TOKEN="$2";          shift 2 ;;
    -m|--monitoring)    MONITORING="true";          shift ;;
    -du|--droplet-user)    DROPLET_USER="$2";          shift 2 ;;
    -dk|--droplet-pub-key) DROPLET_PUBLIC_KEY="$2";    shift 2 ;;
    -sp|--ssh-port)        SSH_PORT="$2";              shift 2 ;;
    -h|--help)             usage ;;
    *) error "Unknown option: $1" ;;
  esac
done

# ── Validation ────────────────────────────────────────────────────
[[ -z "$TOKEN" ]]         && error "DO API token is required. Set \$DIGITALOCEAN_TOKEN or pass --token."
[[ -z "$NAME" ]]          && error "Droplet name is required. Pass --name."
[[ -z "$SSH_KEY" ]]       && error "SSH key ID is required. Pass --ssh-key.\n       Run: curl -s \"https://api.digitalocean.com/v2/account/keys\" -H \"Authorization: Bearer \$DIGITALOCEAN_TOKEN\" | jq '.ssh_keys[] | {id, name}'"
[[ ! -f "$USER_DATA_FILE" ]] && error "cloud-init file not found: $USER_DATA_FILE"
[[ -z "$DROPLET_PUBLIC_KEY" ]] && error "Public key string is required. Pass --droplet-pub-key \"ssh-ed25519 AAAA...\""

command -v jq   &>/dev/null || error "'jq' is required but not installed. brew install jq / apt install jq"
command -v curl &>/dev/null || error "'curl' is required but not installed."

# ── Substitute placeholders in cloud-init template ───────────────
RENDERED_USER_DATA="$(sed \
  -e "s|\${DROPLET_USER}|${DROPLET_USER}|g" \
  -e "s|\${DROPLET_PUBLIC_KEY}|${DROPLET_PUBLIC_KEY}|g" \
  -e "s|\${SSH_PORT}|${SSH_PORT}|g" \
  "$USER_DATA_FILE")"

# ── Build & send request ──────────────────────────────────────────
info "Creating droplet '${NAME}' in ${REGION} (${SIZE} / ${IMAGE}) as user '${DROPLET_USER}'..."

PAYLOAD="$(jq -n \
  --arg     name       "$NAME" \
  --arg     region     "$REGION" \
  --arg     size       "$SIZE" \
  --arg     image      "$IMAGE" \
  --argjson ssh_key    "$SSH_KEY" \
  --arg     monitoring "$MONITORING" \
  --arg     ud         "$RENDERED_USER_DATA" \
  '{
    name:       $name,
    region:     $region,
    size:       $size,
    image:      $image,
    ssh_keys:   [$ssh_key],
    monitoring: $monitoring,
    user_data:  $ud
  }')"

HTTP_BODY_FILE="$(mktemp)"
HTTP_CODE="$(curl -sS -o "$HTTP_BODY_FILE" -w "%{http_code}" \
  -X POST "https://api.digitalocean.com/v2/droplets" \
  -H "Authorization: Bearer ${TOKEN}" \
  -H "Content-Type: application/json" \
  -d "$PAYLOAD")"
HTTP_BODY="$(cat "$HTTP_BODY_FILE")"
rm -f "$HTTP_BODY_FILE"

# ── Handle response ───────────────────────────────────────────────
if [[ "$HTTP_CODE" == "202" ]]; then
  DROPLET_ID="$(printf '%s\n' "$HTTP_BODY" | jq -r '.droplet.id')"
  DROPLET_NAME="$(printf '%s\n' "$HTTP_BODY" | jq -r '.droplet.name')"
  success "Droplet created successfully!"
  echo    "  ID:     ${DROPLET_ID}"
  echo    "  Name:   ${DROPLET_NAME}"
  echo    "  Region: ${REGION}"
  echo    "  Size:   ${SIZE}"
  echo    "  Image:  ${IMAGE}"
  echo    "  User:   ${DROPLET_USER}"
  echo    "  SSH port: ${SSH_PORT}"
  echo    "  Monitoring: ${MONITORING}"
  echo ""
  info "The droplet is provisioning. Run the following to check its status:"
  echo "  curl -s \"https://api.digitalocean.com/v2/droplets/${DROPLET_ID}\" \\"
  echo "    -H \"Authorization: Bearer \$DIGITALOCEAN_TOKEN\" | jq '.droplet | {status, networks}'"
else
  error "API request failed (HTTP ${HTTP_CODE}):\n$(printf '%s\n' "$HTTP_BODY" | jq '.')"
fi

# ── Poll until active ─────────────────────────────────────────────
info "Waiting for droplet to become active..."
 
IP=""
while true; do
  RESPONSE="$(curl -s "https://api.digitalocean.com/v2/droplets/${DROPLET_ID}" \
    -H "Authorization: Bearer ${TOKEN}")"
 
  STATUS="$(printf '%s\n' "$RESPONSE" | jq -r '.droplet.status')"
 
  if [[ "$STATUS" == "active" ]]; then
    IP="$(printf '%s\n' "$RESPONSE" | jq -r '.droplet.networks.v4[] | select(.type=="public") | .ip_address')"
    success "Droplet is active. IP: ${IP}"
    break
  fi
 
  echo -e "  ${YELLOW}Status: ${STATUS}${NC} — checking again in 20s..."
  sleep 20
done
 
# ── Poll until SSH is up ──────────────────────────────────────────
info "Waiting for updates and SSH to become available on port ${SSH_PORT}..."
 
until ssh -p "${SSH_PORT}" \
  -o ConnectTimeout=5 \
  -o StrictHostKeyChecking=no \
  -o BatchMode=yes \
  "${DROPLET_USER}@${IP}" echo "ok" 2>/dev/null; do
  echo -e "  ${YELLOW}SSH not ready yet${NC} — retrying in 45s..."
  sleep 45
done
 
# ── Done ──────────────────────────────────────────────────────────
echo ""
success "Droplet is ready!"
echo -e "  Connect with: ${GREEN}ssh -p ${SSH_PORT} ${DROPLET_USER}@${IP}${NC}"
echo ""
