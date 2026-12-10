# Secure Cloud Infrastructure with Monitoring & Alerting

A production-minded, DevSecOps-hardened AWS infrastructure built with **Terraform** and **Ansible** on **Amazon Linux 2023**.
It isolates application and observability workloads inside a zero-internet private subnet behind an Elastic-IP Bastion Host, applies baseline host hardening (`dnf` security updates on the Bastion, `PermitRootLogin no`, `PasswordAuthentication no`, `PubkeyAuthentication yes`, `/etc/cron.allow` restricted to `root` and `ec2-user`, and disabling `postfix` if installed), enforces IMDSv2 and KMS-encrypted CloudTrail and VPC Flow Logs, and provides real-time metrics, dashboards, and end-to-end alerting with **Prometheus**, **Grafana**, and **Alertmanager**.
Every infrastructure commit is gated by a strict **GitHub Actions** pipeline running `terraform fmt`, `terraform validate`, and `tfsec` (`soft_fail: false`).

---

## Architecture

```text
                                   Internet
                                      |
                         Admin IP (x.x.x.x/32) :22
                                      |
                             Internet Gateway
                                      |
+-------------------------- AWS VPC (10.0.0.0/16) --------------------------+
|                                                                           |
|  Public Subnet (10.0.1.0/24)           Private Subnet (10.0.2.0/24)       |
|  map_public_ip_on_launch = false       No route to 0.0.0.0/0 (Zero NAT)   |
|  +-----------------------------+       +-------------------------------+  |
|  | Bastion Host (AL2023)       |       | App Server (AL2023)           |  |
|  | - Dedicated Elastic IP      |--SSH->| - Node Exporter :9100         |  |
|  | - Node Exporter :9100       |       +-------------------------------+  |
|  | - Allowlisted HTTPS Relay   |                                          |
|  |   (:8888 -> api.telegram)   |       +-------------------------------+  |
|  +-----------------------------+       | Monitoring Server (AL2023)    |  |
|         ^               ^              | - Node Exporter :9100         |  |
|         | :9100 scrape  | :8888 relay  | - Prometheus    :9090         |  |
|         +---------------+--------------| - Alertmanager  :9093         |  |
|                                        | - Grafana       :3000         |  |
|                                        +-------------------------------+  |
|                                                                           |
|  Audit & Telemetry:                                                       |
|  - Multi-Region AWS CloudTrail (Log Validation + KMS) -> Private S3 + CW  |
|  - AWS VPC Flow Logs (ALL traffic) -> KMS-Encrypted CloudWatch Log Group  |
+---------------------------------------------------------------------------+
```

---

## Prerequisites

- **AWS Account** with an IAM deployment principal configured via `aws configure` (`eu-west-1`).
- **Terraform** `>= 1.11.0` (required for native S3 state locking via `use_lockfile = true`).
- **Ansible** `>= 2.14` (`ansible-core`), plus required Galaxy collections installed via:
  `ansible-galaxy collection install -r ansible/collections/requirements.yml`
- **CLI Utilities:** `aws`, `jq`, `curl`, `ssh`, `ssh-keyscan`.

---

## One-Time Bootstrap

### 1. S3 Remote State Bucket (Must Exist Before First `terraform init`)
Terraform stores its state in `tm471-tfstate-22512518` with native S3 `.tflock` locking, versioning, server-side encryption, and public access blocked:

```bash
aws s3api create-bucket \
  --bucket tm471-tfstate-22512518 \
  --region eu-west-1 \
  --create-bucket-configuration LocationConstraint=eu-west-1

aws s3api put-bucket-versioning \
  --bucket tm471-tfstate-22512518 \
  --versioning-configuration Status=Enabled

aws s3api put-bucket-encryption \
  --bucket tm471-tfstate-22512518 \
  --server-side-encryption-configuration '{"Rules":[{"ApplyServerSideEncryptionByDefault":{"SSEAlgorithm":"AES256"}}]}'

aws s3api put-public-access-block \
  --bucket tm471-tfstate-22512518 \
  --public-access-block-configuration BlockPublicAcls=true,IgnorePublicAcls=true,BlockPublicPolicy=true,RestrictPublicBuckets=true
```

### 2. SSH Key Pair
Generate the dedicated ED25519 key pair outside the repository (never committed):

```bash
ssh-keygen -t ed25519 -f ~/.ssh/aws-project-key -C "tm471-project"
```

### 3. Terraform Variables (`terraform/terraform.tfvars`)
Create `terraform/terraform.tfvars` (gitignored) with your administrator public IP in `/32` CIDR notation:

```hcl
admin_ip = "YOUR_PUBLIC_IP/32"
```

### 4. Ansible Vault Password & Encrypted Secrets
Secrets are never stored in plaintext in Git. Create `.vault_pass` (gitignored) at the repository root and encrypt `ansible/group_vars/monitoring/vault.yml`:

```bash
umask 077
printf '%s\n' 'CHOOSE_A_STRONG_VAULT_PASSWORD' > .vault_pass

ansible-vault create ansible/group_vars/monitoring/vault.yml --vault-password-file .vault_pass
```

Populate `ansible/group_vars/monitoring/vault.yml` and `ansible/group_vars/bastion/vault.yml` (encrypting both with `ansible-vault`):

```yaml
# ansible/group_vars/monitoring/vault.yml
---
vault_telegram_bot_token: "<YOUR_TELEGRAM_BOT_TOKEN>"
vault_telegram_chat_id: <YOUR_NUMERIC_TELEGRAM_CHAT_ID>
vault_grafana_admin_password: "<YOUR_STRONG_GRAFANA_ADMIN_PASSWORD>"
vault_healthchecks_watchdog_url: "https://hc-ping.com/<WATCHDOG_CHECK_UUID>"
```

```yaml
# ansible/group_vars/bastion/vault.yml
---
vault_healthchecks_bastion_url: "https://hc-ping.com/<BASTION_CHECK_UUID>"
```

> **Dead-Man's Switch Setup (`healthchecks.io`):** Create two separate checks on the free plan of [healthchecks.io](https://healthchecks.io), each configured with a **5-minute period**, a **10-minute grace time**, and email notifications, using the canonical `https://hc-ping.com/<uuid>` URL format (required by the Bastion relay allowlist). **Treat both ping URLs as secrets**—anyone who obtains a ping URL can spoof heartbeats and mask a real outage—and note that **deleting a check in `healthchecks.io` silently disables the dead-man's switch** because pings to a deleted UUID stop triggering missed-heartbeat alarms.

### 5. Download Monitoring Tarballs Offline (`ansible/files/`)
Because the private subnet intentionally has **no NAT Gateway and no internet route**, target instances cannot download binaries from GitHub/Grafana CDNs directly, and committing ~240 MB of release tarballs to Git bloats repository history. Instead, fetch the pinned release archives onto the Ansible control node once:

```bash
./scripts/fetch_archives.sh
```

---

## Full Run Order

> **Warning on Instance Recreation:** Modifying the AMI parameter or instance immutable attributes recreates EC2 instances and assigns new private IPs (while the Bastion Elastic IP remains static). In particular, **after any Bastion rebuild, re-run `./scripts/generate_inventory.sh` (which refreshes `ansible/group_vars/monitoring/relay.yml` with the new Bastion private IP), re-run `./scripts/bootstrap_known_hosts.sh`, and re-run `ansible-playbook site.yml` against `bastion` and `monitoring`**.

```bash
# 1. Initialize Terraform (use -reconfigure whenever backend settings change)
terraform -chdir=terraform init -reconfigure

# 2. Validate, plan, and apply AWS infrastructure
terraform -chdir=terraform validate
terraform -chdir=terraform plan -var="admin_ip=$(curl -s ifconfig.me)/32" -out=tfplan
terraform -chdir=terraform apply tfplan

# 3. Generate ansible/inventory.ini dynamically from Terraform JSON outputs
./scripts/generate_inventory.sh

# 4. Populate ~/.ssh/known_hosts for Bastion and (via Bastion) both private hosts
./scripts/bootstrap_known_hosts.sh

# 5. Harden all hosts and deploy Node Exporter, Alertmanager, Prometheus, and Grafana
cd ansible
ansible-playbook site.yml
```

---

### Reproducibility

On **10 December 2026**, the entire stack underwent a full rebuild from code following an unplanned AMI replacement when AWS published a new Amazon Linux 2023 image to the canonical SSM parameter. All three EC2 instances (`bastion`, `app_server`, and `monitoring_server`) were destroyed and recreated with new private IP addresses (while the Bastion Elastic IP persisted), `./scripts/generate_inventory.sh` (followed by `./scripts/bootstrap_known_hosts.sh`) was re-run to regenerate inventory and host trust from Terraform outputs, and `ansible-playbook site.yml` completed across the fresh hosts with `failed=0`. Because the replacement was unplanned, any manual hotfix or undocumented host state on the previous instances would have been lost—proving that the repository code alone reproduces a working, hardened, and monitored environment end to end.

---

## Accessing Web Interfaces via SSH Tunnels

Grafana (`:3000`), Prometheus (`:9090`), and Alertmanager (`:9093`) run on the private monitoring server and have no public exposure. Forward all three ports through the Bastion Elastic IP:

```bash
BASTION_IP="$(terraform -chdir=terraform output -raw bastion_public_ip)"
MON_IP="$(terraform -chdir=terraform output -raw monitoring_server_private_ip)"

ssh -f -N -i ~/.ssh/aws-project-key \
  -L 3000:${MON_IP}:3000 \
  -L 9090:${MON_IP}:9090 \
  -L 9093:${MON_IP}:9093 \
  ec2-user@${BASTION_IP}
```

- **Grafana:** `http://127.0.0.1:3000` (user: `admin`, password: `vault_grafana_admin_password`, anonymous access disabled; pre-provisioned with `TM471 Infrastructure Overview` dashboard).
- **Prometheus:** `http://127.0.0.1:9090` (scrapes `prometheus`, `alertmanager`, and `node_exporter` on `bastion`, `app`, and `monitoring` every `15s` with `role` labels, with `Restart=on-failure` systemd self-healing).
- **Alertmanager:** `http://127.0.0.1:9093` (grouped by `alertname` and `instance`).

### Demonstrating a Real Alert (End-to-End Rule Evaluation, Grouping & Recovery)

Unlike a synthetic API payload, stopping `node_exporter` on the live `app` host exercises the complete observability chain: **Node Exporter failure -> Prometheus scrape detection -> `for: 2m` flap-filter hold -> Alertmanager `group_wait` grouping -> Bastion HTTPS relay -> Telegram `[FIRING]` delivery -> service recovery -> Telegram `[RESOLVED]` delivery**.

#### Exact Procedure

1. **Record start time and load your SSH key into `ssh-agent`** (so `ssh -J` authenticates cleanly across both hops), with the monitoring SSH tunnel from the section above open in Terminal 1:
   ```bash
   date -u +%H:%M:%S
   eval "$(ssh-agent -s)"
   ssh-add ~/.ssh/aws-project-key
   ```
2. **In Terminal 2, SSH into `app_server` through the Bastion Host and stop `node_exporter`:**
   ```bash
   ssh -J ec2-user@$(terraform -chdir=terraform output -raw bastion_public_ip)           ec2-user@$(terraform -chdir=terraform output -raw app_server_private_ip)

   sudo systemctl stop node_exporter
   ```
3. **Observe detection, pending hold, and firing:**
   - In Prometheus (`http://127.0.0.1:9090`), query `up{job="node_exporter", role="app"}`—it drops to `0` on the next 15-second scrape.
   - Open **Status -> Alerts**: `InstanceDown` enters **`Pending`** and deliberately holds there for **2 full minutes** (`for: 2m`) before transitioning to **`Firing`**. That 2-minute `for` duration is what separates a real host/service outage from a transient single-packet drop or daemon restart blip.
   - Open Alertmanager (`http://127.0.0.1:9093`): `InstanceDown` appears, waits out `group_wait: 30s` to batch any simultaneous alerts on the same instance, and delivers the **`[FIRING]`** notification to Telegram.
4. **Recover the service on `app_server` and record end time:**
   ```bash
   sudo systemctl start node_exporter
   exit
   date -u +%H:%M:%S
   ```
   - `up{job="node_exporter", role="app"}` returns to `1` within one 15-second scrape, Prometheus clears `InstanceDown`, and because `send_resolved: true` is enabled, Alertmanager follows up with the **`[RESOLVED]`** Telegram message.

#### Measured Live Run Timings (10 December 2026 against `app_server` `10.0.2.99`)

| Step | Measured UTC Time (Elapsed) | What This Step Proves |
| :--- | :--- | :--- |
| 1. `sudo systemctl stop node_exporter` on `app` | `12:21:28 UTC` (`+0s`) | Real target service failure injected on an isolated private subnet host. |
| 2. `up{job="node_exporter", role="app"}` drops to `0` | `12:21:38 UTC` (`+10s`) | Prometheus 15-second scrape loop detects the failed endpoint within a single scrape cycle. |
| 3. `InstanceDown` enters `Pending` in Prometheus | `12:21:48 UTC` (`+20s`) | 15-second rule evaluation engine matches `up == 0` and starts the `for: 2m` hold timer without paging prematurely. |
| 4. `InstanceDown` transitions `Pending` -> `Firing` | `12:23:48 UTC` (`+2m 20s`) | Outage persisted across the full 120-second `for: 2m` threshold (filtering out brief blips) and was pushed to Alertmanager (`12:23:49 UTC`). |
| 5. Telegram **`[FIRING]`** message delivered | `12:24:18 UTC` (`+2m 50s`) | Alertmanager enforced `group_wait: 30s` (`12:23:48 -> 12:24:18`) and delivered via Bastion HTTPS relay to Telegram (**2 min 50 s** total from stop to phone notification). |
| 6. `sudo systemctl start node_exporter` on `app` | `12:24:18 UTC` (`recovery +0s`) | Service restored on `app_server`. |
| 7. `up` returns to `1` & Prometheus clears `InstanceDown` | `12:24:23 UTC` (`+5s`) / `12:24:33 UTC` (`+15s`) | Prometheus detects recovery within 5s and resolves the rule on the next 15s evaluation tick (**15 seconds** to clear in Prometheus). |
| 8. Telegram **`[RESOLVED]`** message delivered | `12:29:20 UTC` (`recovery +5m 02s`) | Because recovery occurred immediately after the `12:24:18` firing flush, Alertmanager respected `group_interval: 5m` before flushing `[RESOLVED]` (if the outage lasts `>= 5m` before restart, `[RESOLVED]` arrives on Telegram in **under 1 minute**). |

### Quick Delivery Check (Synthetic API Payload — Does Not Touch a Host)

For a rapid smoke test of the `Alertmanager -> Bastion Relay -> Telegram` delivery path alone without stopping any service on a host, push a synthetic alert to Alertmanager's v2 API:

```bash
curl -s -X POST http://127.0.0.1:9093/api/v2/alerts \
  -H "Content-Type: application/json" \
  -d '[{
    "labels": {
      "alertname": "EndToEndTestAlert",
      "instance": "monitoring:9100",
      "role": "monitoring",
      "severity": "warning"
    },
    "annotations": {
      "summary": "Manual end-to-end alerting pipeline verification",
      "description": "Confirms Alertmanager -> Bastion allowlisted HTTPS relay -> Telegram delivery."
    }
  }]'
```

---

## Alerting Rules and Thresholds

Defined in `ansible/roles/prometheus/templates/alert_rules.yml.j2` and validated by `promtool check rules`:

| Alert | Expression | `for` | Severity | Rationale for `for` Duration |
| :--- | :--- | :--- | :--- | :--- |
| `Watchdog` | `vector(1)` | *(immediate)* | `none` | Always-firing dead-man's switch routed exclusively to `healthchecks.io` (`repeat_interval: 1m`, never sent to Telegram). Paired with `bastion-heartbeat.timer` (`OnUnitActiveSec=5min`): a dead Bastion silences both checks, while a dead monitoring stack silences only `Watchdog`. |
| `AlertmanagerDown` | `up{job="alertmanager"} == 0` | `5m` | `critical` | Surfaces an Alertmanager crash directly in Prometheus and Grafana; because a down Alertmanager cannot deliver its own alert, external notification of this failure is covered by the `Watchdog` heartbeat ceasing to arrive at `healthchecks.io`. |
| `InstanceDown` | `up == 0` | `2m` | `critical` | Equals 8 consecutive missed 15s scrapes—prevents false pages on single packet drops or `sshd`/service reloads while alerting rapidly on genuine host failures. |
| `HighCpuUsage` | `100 - (avg by (instance, role) (rate(node_cpu_seconds_total{mode="idle"}[5m])) * 100) > 85` | `10m` | `warning` | Filters short, legitimate CPU bursts (such as `dnf` security updates or TSDB compaction) and fires only on sustained saturation. |
| `HighMemoryUsage` | `(node_memory_MemAvailable_bytes / node_memory_MemTotal_bytes) * 100 < 10` | `10m` | `warning` | Avoids transient page-cache spikes while catching genuine memory leaks before the Linux OOM killer terminates services. |
| `LowDiskSpace` | `(1 - (node_filesystem_avail_bytes{mountpoint="/",fstype!~"tmpfs\|overlay"} / node_filesystem_size_bytes{mountpoint="/",fstype!~"tmpfs\|overlay"})) * 100 > 85` | `10m` | `warning` | Disk growth is gradual; 10 minutes confirms persistent root volume pressure (excluding ephemeral `tmpfs`/`overlay` mounts). |
| `SwapUsageHigh` | `(node_memory_SwapFree_bytes / node_memory_SwapTotal_bytes) < 0.2 and node_memory_SwapTotal_bytes > 0` | `10m` | `warning` | Makes EBS swap consumption visible before page-thrashing degrades monitoring; sustained `<20%` free swap signals real RAM pressure rather than healthy headroom. |

---

## Security Decisions & Justified `tfsec` Exceptions

### Baseline Host Hardening vs. Full CIS Benchmark Profile
The `hardening` Ansible role implements six targeted baseline controls (`dnf` security updates on the internet-connected Bastion, `PermitRootLogin no`, `PasswordAuthentication no`, `PubkeyAuthentication yes`, `/etc/cron.allow` limited to `root` and `ec2-user`, and stopping/disabling `postfix` when present). A full CIS Amazon Linux 2023 Level 1 profile requires hundreds of additional controls—covering `auditd` rules, kernel `sysctl` network/memory parameters, filesystem mount options, disk partitioning, and package integrity verification—applied and audited with **OpenSCAP** or **ComplianceAsCode** profiles and formally reviewed; accordingly, this role is an honest baseline aligned with CIS guidance rather than a certified CIS Level 1 profile.

### Architectural Security Controls
1. **Amazon Linux 2023 via SSM Public Parameter:** AL2 reached EOL on 30 June 2026. Resolving `/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64` guarantees AWS's latest canonical release without fragile AMI name wildcard matching, and host patching uses `dnf` (`security: true`).
2. **Bastion Elastic IP & Disabled Subnet Public IP Auto-Assign:** Attaching a dedicated EIP to the Bastion allows `map_public_ip_on_launch = false` on the public subnet, eliminating accidental public exposure of future instances.
3. **Strict SSH Host Key Verification:** `host_key_checking = True` is enforced in `ansible.cfg` with no `StrictHostKeyChecking=no` overrides; `scripts/bootstrap_known_hosts.sh` populates `~/.ssh/known_hosts` for the Bastion and scans private hosts through the verified Bastion tunnel.
4. **IMDSv2 & Encrypted EBS:** Every EC2 instance enforces `http_tokens = "required"` (`hop_limit = 1`) to mitigate SSRF credential theft, and encrypts root EBS volumes at rest.
5. **CloudTrail vs. VPC Flow Logs (Defense-in-Depth Auditing):**
   - **CloudTrail** answers *"Who performed which AWS control-plane API action, when, and from where?"* (e.g., Security Group edits, IAM changes, instance launches), stored in a private, versioned, KMS-encrypted S3 bucket with log file integrity validation and 90-day lifecycle expiration. The CloudTrail audit bucket intentionally does not record S3 server access logs into itself, avoiding an unbounded self-logging feedback loop, and sets `force_destroy = false` so audit evidence cannot be wiped accidentally. Recording S3 access logs properly would require a second dedicated access-log bucket with its own lifecycle expiration rule and its own bucket policy condition granting `logging.s3.amazonaws.com` write permissions.
   - **VPC Flow Logs** answer *"What network packets actually traversed or were rejected by VPC network interfaces?"* (e.g., blocked SSH scans, lateral movement attempts), delivered to a KMS-encrypted CloudWatch Log Group with 30-day retention. Both are required because control-plane abuse and data-plane network reconnaissance occur on completely separate layers.
6. **Allowlisted Bastion HTTPS Relay Scoped Exclusively to Monitoring (`tm471-alert-relay-client`):** Instead of adding a paid NAT Gateway that opens full outbound internet routing for private instances, a minimal Python `CONNECT` proxy bound strictly to the Bastion's private IP (`:8888`) forwards **only** `api.telegram.org:443` and `hc-ping.com:443`. Access to TCP/8888 on `bastion_sg` is restricted to a dedicated marker Security Group (`tm471-alert-relay-client`, declared with no ingress rules and explicit `egress = []` so AWS removes its default `0.0.0.0/0` egress rule) attached **only** to `monitoring_server`. This prevents a compromised workload on `app_server` from abusing the relay as a covert C2/exfiltration path or flooding/poisoning the alert channel. While the cleaner long-term architecture is splitting `private_sg` into separate `app_sg` and `monitoring_sg` security groups, that larger refactor (touching every internal rule and both private instances) is deliberately kept out of scope here in favor of the minimal additive marker group.

### Documented `tfsec` Suppressions (`soft_fail: false`)
Every suppression in Terraform carries an inline comment and is documented below:

| Rule ID | Resource (`file`) | Justification |
| :--- | :--- | :--- |
| `aws-s3-enable-bucket-logging` | `aws_s3_bucket.cloudtrail` (`terraform/logging.tf`) | Intentional decision: logging an S3 bucket into itself creates an infinite delivery loop, and deploying a separate access-log bucket (requiring an extra bucket, dedicated lifecycle rule, and `logging.s3.amazonaws.com` policy condition) is omitted to keep the audit footprint minimal. |
| `aws-ec2-no-public-egress-sgr` | `aws_security_group_rule.bastion_out_https` (`terraform/security_groups.tf`) | Intentional architectural decision: the Bastion Host requires outbound TCP/443 (`0.0.0.0/0`) to fetch Amazon Linux 2023 `dnf` security updates from dynamic AWS CDN IPs and to relay Alertmanager HTTPS alerts to `api.telegram.org`, whose edge IPs rotate dynamically. Non-HTTPS internet egress is blocked, and private subnet egress is restricted strictly to `10.0.0.0/16`. |
| `aws-iam-no-policy-wildcards` | `aws_iam_role_policy.cloudtrail_cw_policy` & `aws_iam_role_policy.vpc_flow_logs_policy` (`terraform/logging.tf`) | AWS CloudTrail and AWS VPC Flow Logs dynamically create per-region and per-ENI log streams at runtime; the `:log-stream:*` suffix is strictly scoped to each service's dedicated CloudWatch Log Group ARN (`/aws/cloudtrail/tm471-trail` and `/aws/vpc/tm471-flow-logs`) and grants zero access to other log groups. |

---

## Monitoring Host Memory Sizing & EBS Swap Trade-off

The `monitoring_server` runs four daemons concurrently—**Grafana**, **Prometheus** (in-memory TSDB head block + page cache), **Alertmanager**, and **Node Exporter**—on a default `t3.micro` instance (**1 GiB physical RAM**). Without swap, a query or compaction spike leaves the Linux kernel no option except invoking the **OOM killer** against Prometheus or Grafana, which `Restart=on-failure` then restarts straight back into the same memory wall, creating silent metric gaps during incidents.

### What EBS Swap Actually Is (and Is Not)
- The `monitoring_swap` Ansible role provisions a **2 GiB `/swapfile`** (`0600`, `/etc/fstab` persistent, `vm.swappiness=10`) **on `monitoring_server` only**, paired with the `SwapUsageHigh` alert (`SwapFree / SwapTotal < 0.2` for `10m`).
- **Swap on an EBS `gp3` root volume is NOT extra RAM:** EBS is network-attached block storage with orders-of-magnitude higher latency than DRAM. Relying on EBS swap for active working sets hides memory pressure and converts a fast OOM kill into prolonged disk I/O page-thrashing that stalls scrapes and dashboard queries. Here it serves strictly as an emergency shock absorber for cold pages and brief spikes, with `vm.swappiness=10` keeping working sets in RAM and `SwapUsageHigh` surfacing pressure early.

### Honest Sizing Alternative: `t3.micro` + Swap vs. `t3.small` (2 GiB RAM)

Prices below were verified on **10 December 2026** for **`eu-west-1` (EU — Ireland, Linux On-Demand, Shared Tenancy)** via the official **AWS Price List Query API** (`AmazonEC2` service catalog backing the [Amazon EC2 On-Demand Pricing](https://aws.amazon.com/ec2/pricing/on-demand/) and [Amazon EBS Pricing](https://aws.amazon.com/ebs/pricing/) pages):

| Option (`eu-west-1`) | Physical RAM | On-Demand Hourly | Monthly (730 hrs) | Free Tier & Promotional Credit Impact |
| :--- | :--- | :--- | :--- | :--- |
| **`t3.micro`** + 2 GiB `/swapfile` | 1 GiB | `$0.0114 / hr` | `$8.32 / mo` | Eligible for the classic 12-month AWS Free Tier (`750 hrs/mo` across all `t3.micro` instances; running 3 `t3.micro` hosts 24/7 uses `2,190 hrs/mo`). Carves 2 GiB out of the existing 8 GiB `gp3` root volume (`$0.00` extra bill, or **`$0.176 / mo`** at **`$0.088 / GB-month`** if 2 GiB of additional `gp3` storage is provisioned). |
| **`t3.small`** (monitoring host) | 2 GiB | `$0.0228 / hr` | `$16.64 / mo` | Not covered by the classic 12-month `t3.micro` hourly allowance (`+$0.0114/hr` / `+$8.32/mo` over `t3.micro`). On newer credit-based AWS Free Tier / student promotional-credit accounts, both `t3.micro` and `t3.small` draw from USD credits (`t3.small` consumes `~$0.55/day` vs `~$0.27/day`). |

- **Recommendation:** For a **live defense/demo host** that must hold both Prometheus and Grafana reliably (or any deployment backed by AWS promotional credits), **`t3.small` (2 GiB physical RAM)** is the recommended choice—at `~$0.55/day` during demo windows, doubling real DRAM eliminates page-thrashing risk completely while keeping a small swap buffer as last-resort insurance. Keeping `t3.micro` + 2 GiB swap as the repository default ensures zero-dollar compatibility with classic Free Tier accounts during short automated tests.
- **Operational Fact (Resizing Without IP Churn):** Changing an EBS-backed EC2 instance's type (e.g., `t3.micro` -> `t3.small`) performs an **in-place stop-modify-start cycle, NOT an instance recreation**—both the monitoring host's **private VPC IP** and the Bastion's **Elastic IP** survive intact without regenerating SSH host keys or Alertmanager relay configs.

---

## Cost & Cleanup Order

- **Instance & Storage Cost:** Uses three Free-Tier-eligible `t3.micro` instances. Note that AWS charges `$0.005/hour` for an Elastic IP while unassociated (or if multiple EIPs run outside Free Tier limits), and `$1/month` prorated for the customer-managed KMS key (scheduled for 7-day deletion upon destroy).
- **Teardown Order (`force_destroy = false` Audit Protection):**
  Because `aws_s3_bucket.cloudtrail` sets `force_destroy = false`, running `terraform destroy` while the bucket holds CloudTrail objects intentionally fails with `BucketNotEmpty` so audit evidence is never deleted by accident. When an intentional full teardown is required, run the steps in this exact order:
  1. Kill any local background SSH port-forwarding processes:
     ```bash
     pkill -f "ssh -f -N" || true
     ```
  2. Stop CloudTrail from writing new objects during cleanup, then purge all object versions and delete markers from the versioned CloudTrail bucket:
     ```bash
     ACCOUNT_ID="$(aws sts get-caller-identity --query Account --output text)"
     AUDIT_BUCKET="tm471-cloudtrail-logs-${ACCOUNT_ID}"

     aws cloudtrail stop-logging --name tm471-multi-region-trail

     aws s3api list-object-versions --bucket "${AUDIT_BUCKET}" --output json        | jq -c '{Objects: ([.Versions[]?, .DeleteMarkers[]?] | map({Key, VersionId})), Quiet: true}'        | awk 'length($0) > 35'        | while read -r batch; do
           aws s3api delete-objects --bucket "${AUDIT_BUCKET}" --delete "${batch}"
         done
     ```
  3. Destroy all Terraform-managed infrastructure (EC2, EIP, VPC, CloudTrail, Flow Logs, the now-empty CloudTrail S3 bucket, and KMS key):
     ```bash
     terraform -chdir=terraform destroy -var="admin_ip=0.0.0.0/32"
     ```
  4. Keep `tm471-tfstate-22512518` if you plan to redeploy later, or empty its versions and delete it last after `terraform destroy` succeeds.

---

## Known Limitations

- **Single Availability Zone (`eu-west-1a`):** Chosen intentionally for academic simplicity and zero cross-AZ data transfer charges; production deployments should span at least two AZs.
- **Offline Private Subnet Patching:** Because private hosts have no NAT Gateway, OS package updates require either temporary outbound routing, VPC endpoints/private mirrors, or immutable AMI replacement via Terraform.
- **SSH Bastion vs. AWS SSM Session Manager:** Inbound TCP/22 (restricted to `admin_ip/32`) is retained to support agentless Ansible over SSH and local port forwarding; migrating to SSM Session Manager would eliminate inbound port 22 completely.
