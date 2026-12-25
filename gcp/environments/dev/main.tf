# GCP network stack — mirrors aws/modules/vpc (VPC + subnet + security group/ACL).
#
# Cloud mapping notes:
#   - "Security group" -> google_compute_firewall (GCP's traffic-filter primitive)
#   - "ACL"            -> GCP has no separate NACL object; firewall rules play both roles
#   - internet egress  -> not modelled here (the AWS IGW equivalent would be Cloud NAT
#                         or external IPs — add when workloads land)
#
# k8s HA / Availability Zones:
#   GCP subnetworks are REGIONAL — a single subnet already spans every zone of
#   its region (asia-southeast1 → zones a/b/c), unlike AWS where subnets are zonal.
#   Zone spread for k8s HA therefore happens at instance level: pin `zone` on each
#   node so control-plane/worker replicas land in different zones — no per-zone
#   subnets needed. For regional (not just zonal) HA, add a second subnetwork in
#   another region (its own CIDR slice).

resource "google_compute_network" "microservices" {
  name                    = var.network_name
  auto_create_subnetworks = false

  description = "Microservices VPC — GCP slice of the shared 172.16.0.0/16 plan"
}

resource "google_compute_subnetwork" "microservices" {
  name          = "${var.network_name}-subnet-0"
  region        = var.region
  network       = google_compute_network.microservices.id
  ip_cidr_range = var.subnet_cidr
}

# Mirror of the AWS security group (ingress: all from self, egress: all).
# GCP firewalls are ingress-only and stateful — egress is allow-by-default,
# so one permissive internal rule covers both directions.
resource "google_compute_firewall" "microservices_internal" {
  name        = "${var.network_name}-allow-internal"
  network     = google_compute_network.microservices.id
  direction   = "INGRESS"
  priority    = 1000
  description = "Allow all traffic within the VPC range (AWS SG 'self' equivalent)"

  allow {
    protocol = "all"
  }

  source_ranges = [var.vpc_cidr]
}
