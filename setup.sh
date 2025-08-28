#!/bin/bash

# ==============================================================================
# BI Stack Deployment Script
#
# Description:
# This script automates the full setup of a BI stack (MongoDB, Grafana,
# Metabase) on a Debian-based system. It handles Docker installation,
# project directory setup, user-provided credential configuration,
# service startup, health checks, and access information display.
#
# Usage:
# 1. Place this script next to your 'docker-compose.yml'.
# 2. Run with: sudo ./setup.sh
# ==============================================================================

# Exit immediately if a command exits with a non-zero status.
set -e

# --- Color Codes ---
GREEN=$'\033[0;32m'
BRIGHT_GREEN=$'\033[1;32m'
RED=$'\033[0;31m'
YELLOW=$'\033[1;33m'
CYAN=$'\033[0;36m'
PURPLE=$'\033[1;35m'
WHITE=$'\033[1;37m'
NC=$'\033[0m' # No Color

# --- Global Variables ---
DOCKER_CMD="docker" # Default docker command
NEWLY_CREATED_DB=""

# --- Helper Functions ---
info() {
    echo -e "${GREEN}[INFO]${NC} $1"
}

warn() {
    echo -e "${YELLOW}[WARN]${NC} $1"
}

error() {
    echo -e "${RED}[ERROR]${NC} $1"
    exit 1
}

# --- Script Functions ---

install_docker() {
    info "Checking for Docker installation..."
    if command -v docker &> /dev/null; then
        info "Docker is already installed."
    else
        warn "Docker not found. Proceeding with installation..."

        info "Starting Docker installation process..."

        # 1. Update the apt package index and install prerequisites
        info "Updating package lists and installing prerequisites..."
        apt-get update
        apt-get install -y ca-certificates curl gnupg

        # 2. Add Docker’s official GPG key
        info "Adding Docker's official GPG key..."
        install -m 0755 -d /etc/apt/keyrings
        curl -fsSL https://download.docker.com/linux/debian/gpg -o /etc/apt/keyrings/docker.gpg
        chmod a+r /etc/apt/keyrings/docker.gpg

        # 3. Set up the repository
        info "Setting up the Docker APT repository..."
        # This command dynamically gets the CPU architecture and Debian version codename
        echo \
          "deb [arch=$(dpkg --print-architecture) signed-by=/etc/apt/keyrings/docker.gpg] https://download.docker.com/linux/debian \
          $(. /etc/os-release && echo "$VERSION_CODENAME") stable" | \
          tee /etc/apt/sources.list.d/docker.list > /dev/null

        # 4. Install Docker Engine, CLI, and plugins
        info "Updating package lists again for the new repository..."
        apt-get update

        info "Installing Docker Engine, CLI, containerd, and Compose plugin..."
        apt-get install -y docker-ce docker-ce-cli containerd.io docker-buildx-plugin docker-compose-plugin

        # 5. Add the current user to the 'docker' group
        # This avoids needing to use 'sudo' for every docker command.
        # The script detects the user who invoked sudo.

        # PRODUCTION WARNING: This is a convenience for development environments. It has
        # security implications as it grants privileges equivalent to the root user.
        # The user will need to start a new shell (e.g., log out and log back in)
        # for this group membership change to take effect.

        if [ -n "$SUDO_USER" ]; then
            info "Adding user '$SUDO_USER' to the 'docker' group..."
            usermod -aG docker "$SUDO_USER"
        fi

        # 6. Start and enable the Docker service
        info "Starting and enabling the Docker service..."
        systemctl start docker
        systemctl enable docker
        
        # 7. Final verification
        info "Verifying Docker installation..."
        docker --version
        
        info "Docker installation complete."
    fi

    # Check Docker accessibility and set DOCKER_CMD
    info "Ensuring the current user can run Docker commands..."
    if ! sudo docker ps &> /dev/null; then
        error "Docker daemon is not running or misconfigured. Please start Docker and try again."
    fi
    if ! docker ps &> /dev/null; then
         warn "You may need to log out and log back in for docker group permissions to apply."
         warn "For this session, we will use 'sudo' for Docker commands."
         DOCKER_CMD="sudo docker"
    else
         DOCKER_CMD="docker"
         info "Current user can run Docker commands without sudo."
    fi
}


create_env_file() {
    info "Creating the .env file for credentials..."
    if [ -f ".env" ]; then
        warn ".env file already exists. Skipping creation."
        return
    fi

    # Set defaults
    local MONGO_USER_DEFAULT="admin"
    local GF_USER_DEFAULT="admin"

    read -p "Enter MongoDB admin username [${MONGO_USER_DEFAULT}]: " MONGO_USER
    read -s -p "Enter MongoDB admin password (will not be displayed) [admin]: " MONGO_PASS
    echo
    read -p "Enter Grafana admin username [${GF_USER_DEFAULT}]: " GF_USER
    read -s -p "Enter Grafana admin password (will not be displayed) [admin]: " GF_PASS
    echo

    cat > .env << EOL
# --- MongoDB Configuration ---
MONGO_INITDB_ROOT_USERNAME=${MONGO_USER:-$MONGO_USER_DEFAULT}
MONGO_INITDB_ROOT_PASSWORD=${MONGO_PASS:-admin}

# --- Grafana Configuration ---
GF_SECURITY_ADMIN_USER=${GF_USER:-$GF_USER_DEFAULT}
GF_SECURITY_ADMIN_PASSWORD=${GF_PASS:-admin}
EOL

    # Change the owner of the .env file from root to the original user.
    if [ -n "$SUDO_USER" ]; then
        chown "$SUDO_USER:$SUDO_GID" .env
        info "Set ownership of .env to user '$SUDO_USER'."
    fi

    info ".env file created successfully."
}

start_services() {
    info "Starting the BI stack with Docker Compose..."
    $DOCKER_CMD compose up -d
}

check_health() {
    info "Waiting for all services to become healthy. This may take a minute..."
    for i in {1..30}; do
        MONGO_HEALTH=$($DOCKER_CMD ps --filter "name=mongodb" --filter "health=healthy" --quiet)
        GRAFANA_HEALTH=$($DOCKER_CMD ps --filter "name=grafana" --filter "health=healthy" --quiet)
        METABASE_HEALTH=$($DOCKER_CMD ps --filter "name=metabase" --filter "health=healthy" --quiet)

        if [ -n "$MONGO_HEALTH" ] && [ -n "$GRAFANA_HEALTH" ] && [ -n "$METABASE_HEALTH" ]; then
            info "All services are running and healthy."
            return
        fi
        sleep 5
    done
    error "One or more services failed to become healthy. Check logs with '$DOCKER_CMD compose logs'."
}

check_gce_firewall() {
    info "Checking GCE firewall rules..."

    # This function provides instructions but does not create the rule.
    # It will first try to use gcloud to see if the rule exists.
    # If gcloud is not installed, it will issue a generic warning.

    local rule_found=false

    # Step 1: Check for gcloud and the rule itself.
    if command -v gcloud &> /dev/null; then
        # gcloud is installed, so we can perform a proper check.
        if gcloud compute firewall-rules describe allow-bi-stack --format="value(name)" &> /dev/null; then
            info "Firewall rule 'allow-bi-stack' already exists."
            rule_found=true
        else
        # gcloud is not installed, warn the user.
            warn "Firewall rule 'allow-bi-stack' not found."
        fi
    else
        warn "gcloud CLI not found. Cannot automatically verify firewall configuration."
    fi

    # Step 2: If the rule was not found, print detailed instructions.
    if [ "$rule_found" = false ]; then
        info "To enable external access, ensure TCP ports 3000 (Grafana), 3001 (Metabase), and 27017 (MongoDB) are open."

        # Attempt to create a helpful link if running on GCE.
        # Use a 2-second timeout to prevent hangs in non-GCE environments.
        # The '|| echo ""' prevents the script from exiting if curl fails (due to set -e).
        local PROJECT_ID
        PROJECT_ID=$(curl -s --connect-timeout 2 -H "Metadata-Flavor: Google" http://metadata.google.internal/computeMetadata/v1/project/project-id || echo "")

        if [ -n "$PROJECT_ID" ]; then
            local FIREWALL_URL="https://console.cloud.google.com/net-security/firewall-manager/firewall-policies/list?referrer=search&project=$PROJECT_ID"
            echo "An equivalent rule might already exist. You can verify your configuration at the following URL:"
            echo -e "${YELLOW}$FIREWALL_URL${NC}"
        fi

        # Always provide the gcloud command as the definitive way to create the rule.
        echo "The recommended way to create this rule is with the following gcloud command:"
        echo -e "${YELLOW}gcloud compute firewall-rules create allow-bi-stack --direction=INGRESS --priority=1000 --network=default --action=ALLOW --rules=tcp:3000,tcp:3001,tcp:27017 --source-ranges=0.0.0.0/0${NC}"
        warn "Security Note: The --source-ranges=0.0.0.0/0 flag allows access from any IP address. For production, restrict this to known IPs."
    fi
}


display_connection_info() {
    info "Detecting environment (GCE or local)..."
    
    # Source the .env file to get credentials for the output
    if [ -f ".env" ]; then
        # Use set -a to export all variables created
        set -a
        source .env
        set +a
    else
       error "Could not find .env file to print credentials."
    fi
    
    # Detect environment and set variables accordingly.
    if curl -s -f --connect-timeout 2 -H "Metadata-Flavor: Google" http://metadata.google.internal/computeMetadata/v1/instance/name &> /dev/null; then
        info "GCE environment detected."
        SERVER_IP=$(curl -s -H "Metadata-Flavor: Google" http://metadata.google.internal/computeMetadata/v1/instance/network-interfaces/0/access-configs/0/external-ip)
        IP_LABEL=" (Public IP)"
        CLI_CONTEXT=" (from VM)"
        check_gce_firewall # GCE-specific function call.
    else
        info "Local environment detected."
        SERVER_IP="localhost"
        IP_LABEL=" (local)"
        CLI_CONTEXT=""
    fi

cat << EOF

${PURPLE}
+------------------------------------------------------------------------------+
|                ACTION REQUIRED: Create Initial MongoDB Database              |
+------------------------------------------------------------------------------+
|                                                                              |
|  To proceed, your MongoDB instance requires at least one database and one    |
|  collection. The next step is to run a command manually in your terminal.    |
|                                                                              |
|  ${CYAN}Copy the complete command block below and execute it from the same     ${PURPLE}     |
|  ${CYAN}directory that contains your '.env' file.${PURPLE}                                   |
|                                                                              |
+------------------------------------------------------------------------------+
${NC}

${CYAN}Execute this in your terminal:${NC}

${BRIGHT_GREEN}
# --- Start of Command Block ---------------------------------------------------
${WHITE}

# 1. (Optional) Set your desired database and collection names here
${NC}
DB_NAME="my_app_db"
COLLECTION_NAME="records"
${WHITE}
# 2. This command reads credentials from .env and creates the collection
${NC}
docker exec -i mongodb mongosh \\
  --username "\$(grep MONGO_INITDB_ROOT_USERNAME .env | cut -d '=' -f2)" \\
  --password "\$(grep MONGO_INITDB_ROOT_PASSWORD .env | cut -d '=' -f2)" \\
  --quiet \\
  --eval "db.getSiblingDB('\${DB_NAME:-my_app_db}').createCollection('\${COLLECTION_NAME:-records}')"
${BRIGHT_GREEN}
# --- End of Command Block -----------------------------------------------------
${GREEN}
${YELLOW}==>${WHITE} A successful command will output: ${CYAN}{ "ok" : 1 }${WHITE}
${YELLOW}==>${WHITE} If an error occurs, check that the 'mongodb' container is running and that
    your .env file contains the correct root username and password.
${BRIGHT_GREEN}
--------------------------------------------------------------------------------

${YELLOW}+------------------------------------------------------------------------------+
|                    Optional: Explore MongoDB with the CLI                    |
+------------------------------------------------------------------------------+${NC}
|                                                                              |
|  You can interact with your MongoDB instance directly from the command line  |
|  using 'mongosh', the official MongoDB shell. This is useful for manual      |
|  data inspection, debugging, and administrative tasks.                       |
|                                                                              |
+------------------------------------------------------------------------------+

${CYAN}1. How to Start a 'mongosh' Session:${NC}

   The command below ${WHITE}executes 'mongosh' inside your running 'mongodb' container${NC}.
   It uses the credentials from your .env file to log you in automatically.

   ${YELLOW}docker exec -it mongodb mongosh -u \$(grep MONGO_INITDB_ROOT_USERNAME .env | cut -d '=' -f2) -p \$(grep MONGO_INITDB_ROOT_PASSWORD .env | cut -d '=' -f2)${NC}

${CYAN}2. Common 'mongosh' Commands:${NC}

   ${WHITE}Once inside the shell, use these quick commands:${NC}

   *   ${WHITE}show dbs${NC}: Lists all available databases.
   *   ${WHITE}use my_app_db${NC}: Switches to your database context.
   *   ${WHITE}show collections${NC}: Lists all collections in the current database.
   *   ${WHITE}db.records.insertOne({ "key": "value" })${NC}: Inserts one document into 'records'.
   *   ${WHITE}db.records.find().pretty()${NC}: Displays all documents from 'records' in a readable format.
   *   ${WHITE}exit${NC}: Exits the mongosh session.

${WHITE}
--------------------------------------------------------
Server Address: $SERVER_IP$IP_LABEL
--------------------------------------------------------
Service URLs:
    Grafana:   http://$SERVER_IP:3000
      (User: ${GF_SECURITY_ADMIN_USER}, Pass: the one you entered)
    Metabase:  http://$SERVER_IP:3001
      (Create admin account on first visit)
      ${YELLOW}!! When connecting to Mongodb use 'mongodb' (the container name) NOT localhost!!

  ${BRIGHT_GREEN}Access MongoDB with:${NC}
    1. ${YELLOW}CLI${CLI_CONTEXT}:${NC}  docker exec -it mongodb mongosh -u ${MONGO_INITDB_ROOT_USERNAME} -p ${MONGO_INITDB_ROOT_PASSWORD}
    2. ${YELLOW}GUI (Compass, connect from your host):${NC}  mongodb://${MONGO_INITDB_ROOT_USERNAME}:${MONGO_INITDB_ROOT_PASSWORD}@${SERVER_IP}:27017

${NC}
EOF

}

# --- Main Execution ---
main() {
    # Root check
    if [ "$(id -u)" -ne 0 ]; then
      error "This script must be run with sudo or as root."
    fi

    install_docker
    create_env_file
    start_services
    check_health
    display_connection_info
    info "${BRIGHT_GREEN}Setup complete. Have fun with your BI stack!${NC}"
}

# Run the main function
main