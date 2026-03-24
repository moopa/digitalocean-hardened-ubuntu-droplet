# DigitalOcean hardened Ubuntu Droplet Bootstrap Script

A minimal, opinionated script for spinning up hardened Ubuntu droplets on DigitalOcean programmatically via the v2 API that will also tell you when the droplet is fully provisioned and you can login via ssh.

## What it does

The `cloud-init.yaml` template is applied to the droplet on first boot and configures the following:

- **Non-root sudo user** — a named user is created with SSH key authentication and passwordless sudo. Password login is disabled at both the OS and SSH level.
- **SSH hardening** — root login disabled, password authentication disabled, port configurable (default: `22`)
- **UFW firewall** — default deny inbound, with the SSH port, `80` (HTTP), and `443` (HTTPS) opened
- **Fail2ban** — bans IPs after 5 failed SSH attempts within 10 minutes for 1 hour
- **System updates** - All system packages are updated
- **Automatic security updates** — `unattended-upgrades` configured for security-only patches, running nightly at 01:00 UTC via cron
- **Shared memory hardening** — `/run/shm` mounted with `noexec` and `nosuid`

## Repository structure

```
.
├── cloud-init.yaml     # Cloud-init template (supports variable substitution)
├── create-droplet.sh   # Bash script to create a droplet via the DO API
└── README.md
```

## Prerequisites

| Tool | macOS | Linux |
|------|-------|-------|
| `curl` | pre-installed | pre-installed |
| `sed` | pre-installed | pre-installed |
| `jq` | `brew install jq` | `apt install jq` |

You will also need a DigitalOcean API token with write access and ssh_key read access. Create one at **DigitalOcean → API → Generate New Token**.


## Quick start

**1. Clone the repo**
```bash
git clone https://github.com/moopa/digitalocean-hardened-ubuntu-droplet.git
cd digitalocean-hardened-ubuntu-droplet
chmod +x create-droplet.sh
```

**2. Export your API token**
```bash
export DIGITALOCEAN_TOKEN=dop_v1_xxxxxxxxxxxxxxxx
```

**3. Get the ID of the appropriate Digital Ocean SSH key for `-ssh-key`**
```bash
curl -s "https://api.digitalocean.com/v2/account/keys" \
  -H "Authorization: Bearer $DIGITALOCEAN_TOKEN" \
  | jq '.ssh_keys[] | {id, name}'
```

**4. Create a droplet**
```bash
./create-droplet.sh \
  --name my-droplet \
  --ssh-key 12345678 \
  --droplet-pub-key "ssh-ed25519 AAAAC3Nza... user@machine"
```

**5. Connect once provisioned**
```bash
ssh deploy@<droplet-ip>
```

If you used a custom SSH port:
```bash
ssh -p <port> deploy@<droplet-ip>
```

SSH access always uses your key. The provisioned user has passwordless `sudo`.

## Options

| Flag | Description | Default | Required |
|------|-------------|---------|----------|
| `-n, --name` | Droplet name | — | ✓ |
| `-k, --ssh-key` | DO SSH key ID | — | ✓ |
| `-dk, --droplet-pub-key` | Public key string for `authorized_keys` | — | ✓ |
| `-r, --region` | Region slug | `lon1` | |
| `-s, --size` | Size slug | `s-1vcpu-1gb` | |
| `-i, --image` | Image slug | `ubuntu-24-04-x64` | |
| `-u, --user-data` | Path to cloud-init file | `cloud-init.yaml` | |
| `-du, --droplet-user` | Non-root username | `deploy` | |
| `-sp, --ssh-port` | SSH port | `22` | |
| `-t, --token` | API token (overrides `$DIGITALOCEAN_TOKEN`) | — | |
| `-m, --monitoring` | Enable DO monitoring agent | `false` | |
| `-h, --help` | Show help | — | |

## Examples

Minimal (all defaults):
```bash
./create-droplet.sh \
  --name my-droplet \
  --ssh-key 12345678 \
  --droplet-pub-key "ssh-ed25519 AAAAC3Nza... user@machine"
```

Custom region, size and username with your machine ssh id_rsa key:
```bash
./create-droplet.sh \
  --name prod-web \
  --ssh-key 12345678 \
  --droplet-pub-key "$(cat ~/.ssh/id_rsa.pub)" \
  --region nyc1 \
  --size s-2vcpu-2gb \
  --droplet-user james \
  --ssh-port 22000 \
  --monitoring
```

## Reference commands

### List available droplet regions

```bash
curl -s "https://api.digitalocean.com/v2/regions" \
  -H "Authorization: Bearer $DIGITALOCEAN_TOKEN" \
  | jq '[.regions[] | select(.available == true) | {slug, name}]'
```

### List droplet sizes available in a specific region

The most reliable way to check what sizes you can actually use is to query the region directly, as size availability varies per region:

```bash
curl -s "https://api.digitalocean.com/v2/regions" \
  -H "Authorization: Bearer $DIGITALOCEAN_TOKEN" \
  | jq '.regions[] | select(.slug == "lon1") | .sizes'
```

Replace `lon1` with your target region slug.

### List all sizes with pricing

To look up full details (RAM, vCPUs, disk, price) for any size slug:

```bash
curl -s "https://api.digitalocean.com/v2/sizes" \
  -H "Authorization: Bearer $DIGITALOCEAN_TOKEN" \
  | jq '[.sizes[] | {slug, vcpus, memory, disk, price_monthly}]'
```

### List all Ubuntu images if you wish to change the default (24.04 (LTS) x64)

```bash
curl -X GET "https://api.digitalocean.com/v2/images?type=distribution" \
  -H "Authorization: Bearer $DIGITALOCEAN_TOKEN" \
  | jq '[.images[] 
  | select(.distribution == "Ubuntu") 
  | {name, slug, distribution}]'
```

### Find your Digital Ocean SSH key ID

```bash
curl -s "https://api.digitalocean.com/v2/account/keys" \
  -H "Authorization: Bearer $DIGITALOCEAN_TOKEN" \
  | jq '.ssh_keys[] | {id, name}'
```

## Checking droplet status

The script prints a status check command on success. You can also run it manually:
```bash
curl -s "https://api.digitalocean.com/v2/droplets/<droplet-id>" \
  -H "Authorization: Bearer $DIGITALOCEAN_TOKEN" | jq '.droplet | {status, networks}'
```

The droplet status will move from `new` → `active` once provisioned. Cloud-init then runs in the background — allow a minute or two for the full bootstrap to complete after the droplet shows as active.

## Customising the cloud-init template

`cloud-init.yaml` supports three substitution variables which are filled in at runtime by `create-droplet.sh`:

| Placeholder | Replaced with |
|-------------|---------------|
| `${DROPLET_USER}` | Value of `--droplet-user` |
| `${DROPLET_PUBLIC_KEY}` | Value of `--droplet-pub-key` |
| `${SSH_PORT}` | Value of `--ssh-port` |

All other `${...}` expressions in the file (such as `${distro_id}`) are left untouched and evaluated on the droplet itself during boot.

## Security notes

- The non-root user's password is locked at creation — the only way in is via SSH key
- The provisioned user has passwordless `sudo` via `NOPASSWD`
- SSH root login and password authentication are both disabled
- `/run/shm` is mounted `noexec,nosuid` — note this can cause issues with some software (e.g. headless Chrome/Puppeteer). Remove the line from `cloud-init.yaml` if needed
- Security patches are applied automatically; the droplet does **not** auto-reboot after updates
- Note standard system updates will need to be updated via `apt-get`. These have been purposely left out to avoid overwriting your own installs.

## Misc notes

- SSH config is focussed on Ubuntu 24.04 (LTS) x64 and my require some tweaks for older versions.
