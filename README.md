# BI Stack Deployment

A script to quickly deploy a Business Intelligence (BI) stack using Docker on any Debian-based system. Optimized for Google Compute Engine (GCE) with automated firewall checks.
The stack includes:

- **MongoDB**: NoSQL Database
- **Grafana**: Monitoring and Visualization
- **Metabase**: Business Intelligence Tool

## How to Use

**Prerequisite**: A Debian-based Linux system (like Debian or Ubuntu).

1. **Clone the repository:**

    ```bash
    git clone https://github.com/jorsm/bi-stack-deployment.git
    ```

2. **Move into the cloned folder:**

    ```bash
    cd bi-stack-deployment
    ```

3. **Run the setup script:**
    The script handles everything from dependency installation to container startup. It will interactively prompt you to create credentials for the services.

    ```bash
    sudo ./setup.sh
    ```

4. **Follow On-Screen Instructions:**
    After the services are running, the script will display:
    - Access URLs for Grafana and Metabase.
    - A command to create your first MongoDB database and collection. **You must run this command to complete the setup.**

## Accessing Services

Once the deployment is complete, use the URLs provided by the script. The IP address will be detected automatically (public IP on GCE, `localhost` otherwise).

- **Grafana**: `http://<your-vm-ip>:3000`
- **Metabase**: `http://<your-vm-ip>:3001`

> **Note**: When connecting Metabase to MongoDB, use the container name `mongodb` as the host, not `localhost`.

## Firewall Configuration (For Cloud Deployments)

To access the services from the internet, you must open TCP ports `3000`, `3001`, and `27017` in your cloud provider's firewall.

For GCP users, the `setup.sh` script automatically checks if a firewall rule named `allow-bi-stack` exists. If it doesn't, the script provides the `gcloud` command needed to create it.
