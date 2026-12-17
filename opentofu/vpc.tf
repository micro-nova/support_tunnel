# VPC network
resource "google_compute_network" "network" {
  name                    = "support-tunnel-${var.env}"
  auto_create_subnetworks = false
}

# api subnet
resource "google_compute_subnetwork" "api_subnet" {
  name          = "api-${var.env}"
  ip_cidr_range = "10.0.1.0/24"
  network       = google_compute_network.network.id
}

# tunnel server subnet
resource "google_compute_subnetwork" "ts_subnet" {
  name          = "ts-${var.env}"
  ip_cidr_range = "10.0.2.0/24"
  network       = google_compute_network.network.id
}
