# This used to be a resource but destroying & recreating it during dev
# was painful.
data "google_dns_managed_zone" "zone" {
  name = var.env
}

resource "google_dns_record_set" "api" {
  name         = "support-tunnel.${data.google_dns_managed_zone.zone.dns_name}"
  type         = "CNAME"
  ttl          = 300
  managed_zone = data.google_dns_managed_zone.zone.name

  # Points at Cloud Run's domain mapping (api.tf).
  rrdatas = ["ghs.googlehosted.com."]
}
