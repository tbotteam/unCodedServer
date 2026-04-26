#!/bin/bash
set -euo pipefail

# Root check
if [[ $EUID -ne 0 ]]; then
  echo "ERROR: This script must be run as root (sudo)"
  exit 1
fi

# OS check
source /etc/os-release
if [[ "$ID" != "ubuntu" ]]; then
  echo "ERROR: This script requires Ubuntu (detected: $ID)"
  exit 1
fi

case "$VERSION_CODENAME" in
  noble)
    DOCKER_VERSION="5:29.2.1-1~ubuntu.24.04~noble"
    CONTAINERD_VERSION="2.2.1-1~ubuntu.24.04~noble"
    ;;
  jammy)
    DOCKER_VERSION="5:29.2.1-1~ubuntu.22.04~jammy"
    CONTAINERD_VERSION="2.2.1-1~ubuntu.22.04~jammy"
    ;;
  *)
    echo "ERROR: Unsupported Ubuntu version: $VERSION_CODENAME (supported: noble 24.04, jammy 22.04)"
    exit 1
    ;;
esac

LOG="/var/log/uncoded-setup.log"
exec > >(tee -a "$LOG") 2>&1

echo "=== unCoded Setup (Existing VPS): $(date) ==="
echo "=== OS: $PRETTY_NAME ==="

# Check / install Docker
if command -v docker &>/dev/null; then
  echo ">>> Docker found: $(docker --version)"

  if docker --version | grep -q "29\."; then
    echo ">>> Docker version compatible, skipping installation"
  else
    echo ">>> WARNING: Docker version may not be compatible with CapRover"
    echo ">>> Recommended: Docker 29.2.1"
    echo ">>> Keeping current version. If CapRover fails, pin Docker to 29.2.1 manually"
  fi
else
  echo ">>> Docker not found, installing ${DOCKER_VERSION}..."
  apt-get update
  apt-get install -y ca-certificates curl gnupg
  install -m 0755 -d /etc/apt/keyrings
  curl -fsSL https://download.docker.com/linux/ubuntu/gpg | gpg --dearmor -o /etc/apt/keyrings/docker.gpg
  chmod a+r /etc/apt/keyrings/docker.gpg
  echo "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/ubuntu $VERSION_CODENAME stable" > /etc/apt/sources.list.d/docker.list
  apt-get update
  apt-get install -y docker-ce="$DOCKER_VERSION" docker-ce-cli="$DOCKER_VERSION" containerd.io="$CONTAINERD_VERSION" docker-buildx-plugin docker-compose-plugin
  apt-mark hold docker-ce docker-ce-cli containerd.io
  systemctl enable --now docker
fi

# Wait for Docker
echo ">>> Waiting for Docker..."
for i in {1..30}; do
  docker info &>/dev/null && break
  sleep 2
done
docker info &>/dev/null || { echo "ERROR: Docker not ready after 60s!"; exit 1; }

# Firewall - add missing rules only (preserve existing config)
echo ">>> Checking firewall rules..."
ufw allow 22/tcp   comment "SSH"            2>/dev/null || true
ufw allow 80/tcp   comment "HTTP"           2>/dev/null || true
ufw allow 443/tcp  comment "HTTPS"          2>/dev/null || true
ufw allow 3000/tcp comment "CapRover"       2>/dev/null || true
ufw allow 7946/tcp comment "Overlay-TCP"    2>/dev/null || true
ufw allow 7946/udp comment "Overlay-UDP"    2>/dev/null || true
ufw allow 4789/tcp comment "VXLAN-TCP"      2>/dev/null || true
ufw allow 4789/udp comment "VXLAN-UDP"      2>/dev/null || true
ufw allow 2377/tcp comment "Swarm-TCP"      2>/dev/null || true
ufw allow 2377/udp comment "Swarm-UDP"      2>/dev/null || true
ufw allow 4000:4010/tcp comment "CapRover-Apps" 2>/dev/null || true
ufw --force enable

# Check / start CapRover
if docker ps -a --format '{{.Names}}' | grep -q "^caprover$"; then
  if docker ps --format '{{.Names}}' | grep -q "^caprover$"; then
    echo ">>> CapRover is already running"
    docker ps --filter name=caprover --format "ID: {{.ID}}  Status: {{.Status}}"
  else
    echo ">>> CapRover container exists but is stopped, restarting..."
    docker start caprover
  fi
else
  echo ">>> Starting unCoded CapRover..."
  docker pull tbotteam/caprover-full:1.14.1

  docker run -d \
    --name caprover \
    --restart=always \
    -p 80:80 \
    -p 443:443 \
    -p 3000:3000 \
    -p 4000-4010:4000-4010 \
    -e ACCEPTED_TERMS=true \
    -v /var/run/docker.sock:/var/run/docker.sock \
    -v /captain:/captain \
    tbotteam/caprover-full:1.14.1
fi

MAIN_IP=$(hostname -I | awk '{print $1}')
echo ""
echo "========================================="
echo " unCoded Setup Complete!"
echo " IP:        ${MAIN_IP}"
echo " CapRover:  http://${MAIN_IP}:3000"
echo " Password:  captain42"
echo "========================================="
echo "=== Setup finished: $(date) ==="
