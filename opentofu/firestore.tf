# The API's tunnel records (collection `tunnels`). At this scale Firestore's free tier covers
# all storage and reads/writes, so the API can stay on permanently at no cost.
resource "google_firestore_database" "api" {
  name        = "(default)"
  location_id = var.region
  type        = "FIRESTORE_NATIVE"
}

resource "google_project_iam_member" "api_firestore" {
  project = data.google_project.project.project_id
  role    = "roles/datastore.user"
  member  = "serviceAccount:${google_service_account.api.email}"
}
