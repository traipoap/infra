# Server Security Hardening Plan — Kubernetes Lab on Proxmox

> Reference: [Debian.Club — Server Security Hardening Guide](https://www.debian.club/en/server/security)
> Applied to the actual structure of this repo (7 nodes: super-node `.9`, masters `.11–.13`, workers `.21–.23`)

## 1. Goals and Scope

Raise the security baseline of all 7 cluster nodes following the 5 steps of the guide, translated into Ansible work that is reproducible across the whole cluster instead of manual per-node changes.

**Principles:**
- **Least privilege** — no root for day-to-day work, restrict permissions to only what is needed
- **Defense in depth** — SSH hardening + firewall + fail2ban + auto-updates working together in multiple layers
- **Test before expanding** — work phase by phase, pilot on 1 node whenever there is a risk of locking yourself out

## 2. Current Status (what already exists)

| Item | Status |
|---|---|
| IPv6 disabled | ✅ Done in `00-prerequisites.yml` |
| SSH key via cloud-init | ✅ Present (`ssh_public_keys` in `secrets.auto.tfvars`) — but **it is still unknown whether password auth is disabled — must verify first** |
| Garage admin API bound to loopback | ✅ Done |
| TLS 1.2+ on HAProxy | ✅ Done |
| Root login / password auth restricted | ❌ Not done yet |
| Firewall (UFW) | ❌ Not done yet |
| Automatic security updates | ❌ Not done yet |
| Fail2ban | ❌ Not done yet |
| Kernel/sysctl hardening | ❌ Not done yet (beyond guide scope — optional extra) |

## 3. Proposed File Structure (all new)

```text
ansible/
├── playbooks/
│   └── 06-security-hardening.yml          # new playbook (following current numbering)
├── inventory/
│   ├── group_vars/                         # must sit next to the inventory file — ansible/group_vars/ is not loaded
│   │   ├── all.yml                             # variables shared by all nodes
│   │   ├── load_balance.yml                      # super-node: NFS/Garage/HAProxy/syslog ports
│   │   ├── controlplan.yml                       # 6443, etcd 2379-2380, 10250, 8472/udp
│   │   └── workernode.yml                        # 10250, 8472/udp, (NodePort if used)
│   └── host_vars/
│       └── 192.168.1.10.yml                     # UFW pilot node (enable firewall on this node first)
└── roles/security-hardening/
    ├── defaults/main.yml                       # toggle for every item (can be disabled one at a time)
    ├── tasks/
    │   ├── main.yml                             # includes per phase
    │   ├── ssh.yml                                # Phase 1
    │   ├── updates.yml                            # Phase 2 (unattended-upgrades)
    │   ├── fail2ban.yml                           # Phase 3
    │   ├── firewall.yml                           # Phase 4 (UFW) — riskiest
    │   └── sysctl.yml                               # Phase 5 (optional)
    ├── handlers/main.yml                       # restart ssh / fail2ban (validated before restart)
    └── templates/
        ├── 50-hardening.conf.j2                    # sshd drop-in
        ├── jail.local.j2                            # fail2ban
        ├── 20auto-upgrades.j2                        # apt periodic
        └── 99-hardening.conf.j2                    # sysctl
```

**Notes on repo conventions:**
- `quickstart.sh` has a `PLAYBOOKS` array — `06-security-hardening.yml` must be added to it when ready
- There was no `group_vars/` at all — this is a good opportunity to move variables from inline to group_vars (but if you don't want to change much, using vars in the playbook is fine too)
- On Debian 12 the service is named `ssh`, not `sshd` (sshd works as an alias) — use `ansible.builtin.service: name=ssh` or check with `systemctl list-units 'ssh*'`

## 4. Phase-by-Phase Plan

### Phase 0 — Preparation and safety net (before touching anything on the whole cluster)

1. **Verify SSH key login actually works on every node** — `ssh traipoap@<ip>` must log in without a password. If the key is not in place yet, do that first (or use `ssh-copy-id`)
2. **Keep 1–2 sessions open per node** while changing sshd/UFW — so you can recover if something is misconfigured
3. **Terraform/Proxmox snapshot** the nodes to be touched in Phase 4 (UFW) — the fastest rollback is reverting the VM
4. Dry-run everything first: `ansible-playbook ... --check --diff`

### Phase 1 — User & SSH hardening (guide steps 1–2)

**Files:** `roles/security-hardening/tasks/ssh.yml`, `templates/50-hardening.conf.j2`

Debian 12 already ships `Include /etc/ssh/sshd_config.d/*.conf` → use a drop-in instead of editing the main file (safer, easy to undo)

```yaml
# /etc/ssh/sshd_config.d/50-hardening.conf
PermitRootLogin no
PasswordAuthentication no
PubkeyAuthentication yes
KbdInteractiveAuthentication no
MaxAuthTries 3
MaxSessions 10
LoginGraceTime 30
ClientAliveInterval 300
ClientAliveCountMax 2
X11Forwarding no
# AllowGroups sudo        # ← enable later if wanted (lockout risk if the group is wrong)
# AllowTcpForwarding no   # ← opt-in if SSH tunneling is not used
```

**Ansible tasks:**
- `copy` the drop-in file (idempotent)
- restart handler **with validation first**: `sshd -t && systemctl restart ssh` (use `ansible.builtin.command` + `changed_when`, or a handler that runs `sshd -t` first)
- **Task checking that user `traipoap` is in the `sudo` group** (guide step 1) — do it with the `user` module or an assert
- **Check before disabling password:** run a task that tests key-based auth from the control node first (or at least confirm that `ssh_public_keys` is seeded on every node)

**Test after doing it (per node):** open a new terminal → key login works, password login must be rejected, `sudo sshd -T | grep -E 'permitrootlogin|passwordauthentication'`

### Phase 2 — Automatic security updates (guide step 4)

**Files:** `tasks/updates.yml`, `templates/20auto-upgrades.j2`

- `apt`: `unattended-upgrades`, `apt-listchanges`
- Manage `/etc/apt/apt.conf.d/20auto-upgrades` with a template:
  ```
  APT::Periodic::Update-Package-Lists "1";
  APT::Periodic::Unattended-Upgrade "1";
  APT::Periodic::AutocleanInterval "7";
  ```
- **Decide on reboots:** unattended-upgrades has no auto-reboot by default → kernel security updates will not take effect until you reboot yourself
  - Option A (recommended for the lab): no auto-reboot — manual monthly rolling reboots (drain one node at a time)
  - Option B: set `Unattended-Upgrade::Automatic-Reboot "true"` + a time — **careful with cluster nodes** (simultaneous reboot = cluster down) → if used, reboot one node at a time via a separate playbook, or use schedules that do not collide

### Phase 3 — Fail2ban (guide step 5)

**Files:** `tasks/fail2ban.yml`, `templates/jail.local.j2`

```ini
[DEFAULT]
ignoreip = 127.0.0.1/8 ::1 192.168.1.0/24 100.64.0.0/10   # ← prevent banning yourself/automation/Tailscale peers
bantime  = 1h
findtime = 10m
maxretry = 5

[sshd]
enabled = true
```

**Things to watch out for in this repo:**
- **`ignoreip` must include the control node IP (the machine running Ansible)** — if fail2ban bans your own machine you immediately lock out automation (but if Phase 1 already disabled password auth, brute force is moot anyway — fail2ban here is defense-in-depth + reduced log noise)
- Debian 12 uses the `systemd` backend (reads journal) — no extra configuration needed
- Do not edit `jail.conf` directly — template `jail.local` per the guide

### Phase 4 — UFW firewall (guide step 3) ⚠️ riskiest phase

**Files:** `tasks/firewall.yml`, per-group group_vars

**Matrix of ports to open (inbound):**

| Group | Port (inbound) | Notes |
|---|---|---|
| All nodes | `22/tcp` (from admin subnets: lab LAN `192.168.1.0/24` + Tailscale CGNAT `100.64.0.0/10`) | **must allow before enabling, always** |
| All nodes | all outgoing | `ufw default allow outgoing` |
| masters (`.11–.13`) | `6443/tcp` (Kubernetes API), `2379-2380/tcp` (etcd peer), `10250/tcp` (kubelet), `8472/udp` (Cilium VXLAN) | etcd on masters only |
| workers (`.21–.23`) | `10250/tcp`, `8472/udp`, `30000-32767/tcp` (if NodePort is used) | workers do not receive 6443/etcd from outside (outbound to masters is covered by default allow outgoing) |
| super-node (`.9`) | `80/tcp` (L7 LB), `2049/tcp` (+`111`, mountd — see caveats), `3900/tcp` (Garage S3), `514` (syslog in), `8080` (HAProxy stats — `admin_only: true`, restricted to the admin subnets) | NFS: rpcbind/mountd use random ports → should fix ports in `/etc/nfs.conf` or accept only 2049 if clients mount directly |

**Kubernetes + UFW specific caveats (very important):**

1. **`DEFAULT_FORWARD_POLICY="DROP"` in `/etc/default/ufw`** — UFW sets the FORWARD chain policy to DROP, which **can break cross-node pod-to-pod networking** (pod-overlay traffic goes through FORWARD) → on cluster nodes it must be set to `ACCEPT` or tested very carefully
2. **Enable order:** install → set default deny incoming → allow SSH → allow group ports → `ufw --force enable` — never enable before allowing SSH
3. **Pilot first:** enable on a single worker-1 → check the cluster before expanding:
   ```bash
   kubectl get nodes -o wide                          # every node still Ready
   # test cross-node pod-to-pod, NFS mount, Garage S3, HAProxy L7
   ```
4. **Use the `community.general.ufw` module** (requires `ansible-galaxy collection install community.general`) or raw `command: ufw --force ...` — pick whichever matches repo policy (currently no collections are pinned)
5. **Rollback:** `ufw disable` on the broken node — keep it as the first way out

### Phase 5 — Kernel & sysctl hardening (beyond guide scope — optional)

**Files:** `tasks/sysctl.yml`, `templates/99-hardening.conf.j2`

```
net.ipv4.tcp_syncookies = 1
net.ipv4.conf.all.rp_filter = 1
net.ipv4.conf.all.accept_redirects = 0
net.ipv4.conf.all.send_redirects = 0
net.ipv4.icmp_echo_ignore_broadcasts = 1
net.ipv4.conf.all.log_martians = 1
kernel.kptr_restrict = 1          # may affect observability — opt-in
kernel.dmesg_restrict = 1         # may affect debugging — opt-in
kernel.yama.ptrace_scope = 1
```

Do this phase after Phases 1–4 are stable, and test that it does not affect CNI/pod-network performance

### Phase 6 — Verify + documentation

- Run the full verification checklist (§6)
- Add `06-security-hardening.yml` to `quickstart.sh`
- Update the **Security** section in `README.md` to reflect what was added
- Record results in `docs/` (this file) as a baseline for future comparison

## 5. Recommended Rollout Order

```mermaid
graph TD
    P0["Phase 0: verify keys + snapshots + dry-run"] --> P1["Phase 1: SSH hardening (all nodes)"]
    P1 --> V1{"key login works? / test per node"}
    V1 -->|pass| P2["Phase 2: unattended-upgrades"]
    V1 -->|fail| RB1["undo: remove drop-in + restart ssh"]
    P2 --> P3["Phase 3: fail2ban (+ignoreip control node)"]
    P3 --> P4["Phase 4: UFW — pilot worker-1 → check cluster → expand"]
    P4 --> V4{"nodes Ready? pod-to-pod? NFS/Garage?"}
    V4 -->|broken| RB4["ufw disable + check FORWARD policy"]
    V4 -->|pass| P5["Phase 5: sysctl (optional)"]
    P5 --> P6["Phase 6: verify + docs + quickstart.sh"]
```

## 6. Post-Implementation Verification Checklist

```bash
# SSH (per node)
sudo sshd -T | grep -Ei 'permitrootlogin|passwordauthentication|pubkeyauthentication'
# must show: permitrootlogin no / passwordauthentication no / pubkeyauthentication yes

# Firewall
sudo ufw status verbose                 # must show default deny (incoming) + ports per the matrix
sudo ufw status numbered

# Fail2ban
sudo fail2ban-client status sshd        # jail must be enabled, not banning your own IP

# Auto-updates
sudo apt-config dump | grep -A2 Periodic
systemctl status unattended-upgrades

# Cluster still healthy
kubectl get nodes -o wide               # every node Ready
kubectl run -it --rm nettest --image=busybox -- ping -c3 <cross-node-pod-ip>
showmount -e 192.168.1.9               # NFS still mountable from workers
curl -s http://192.168.1.9:3900        # Garage S3 endpoint responds

# Sysctl (Phase 5)
sudo sysctl net.ipv4.tcp_syncookies net.ipv4.conf.all.rp_filter
```

## 7. Risks and Rollback Paths

| Risk | Prevention | Rollback |
|---|---|---|
| Locking yourself out of SSH | Phase 0: verify keys on every node + keep sessions open + disable password only after confirming keys work | Delete `/etc/ssh/sshd_config.d/50-hardening.conf` → `systemctl restart ssh` (if still locked out, use the Proxmox console/serial) |
| Cluster networking breaks after enabling UFW | Pilot worker-1 first, check FORWARD policy, test pod-to-pod/NFS/Garage at every step | `ufw disable` on the broken node |
| Fail2ban bans the control node | `ignoreip` with the control node IP + lab subnet in jail.local | `fail2ban-client unban <ip>` / `systemctl stop fail2ban` |
| Auto-update reboots all nodes simultaneously | Do not set Automatic-Reboot, manual rolling reboots | Set `APT::Periodic::Unattended-Upgrade "0"` |
| UFW blocks NFS mountd/rpcbind (random ports) | Use 2049 only + fix mountd ports in `/etc/nfs.conf` if mounts fail | Temporarily `ufw disable`, then plan the ports properly |

## 8. Decisions to Make Before Implementation

1. **UFW: module or raw command?** — `community.general.ufw` is cleaner but adds a dependency
2. **Should NodePort 30000-32767 be opened on workers?** — depends on whether exposed services use NodePort or go through Istio Gateway/HAProxy only
3. **Auto-reboot for kernel updates?** — recommended not to do in the lab (manual monthly rolling reboots)
4. **`AllowGroups sudo` / `AllowTcpForwarding no`** — enable or not in Phase 1 (recommendation: keep off until stable)
5. **Where does syslog 514 receive from?** — README says the super-node receives 514 → check with `ss -tulpn` on `.9` before writing rules