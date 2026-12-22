#!/usr/bin/env bash
# Prepara Google Cloud y GitHub para el workflow backup-drive.yml. Se corre una vez
# (es idempotente) con una cuenta que administre el proyecto GCP y los repos.
#
#   PROJECT_ID=<proyecto-gcp> FOLDER_ID=<id-carpeta-drive> ./scripts/setup-backup-drive.sh
#
# FOLDER_ID es el último tramo de la URL de una carpeta dentro de una Unidad
# compartida (una cuenta de servicio no tiene cuota para subir a "Mi unidad").
set -euo pipefail

: "${PROJECT_ID:?falta PROJECT_ID}"
: "${FOLDER_ID:?falta FOLDER_ID}"

ORG=ArleaIA
REPOS=(Arlea-api arlea-front arlea-worker Arlea-scrapper kalai-platform github-wf)
SA_NAME=kalai-backup
SA_EMAIL="$SA_NAME@$PROJECT_ID.iam.gserviceaccount.com"
POOL=github-backup
PROVIDER=github

gcloud services enable iam.googleapis.com iamcredentials.googleapis.com \
  sts.googleapis.com drive.googleapis.com --project="$PROJECT_ID"

gcloud iam service-accounts describe "$SA_EMAIL" --project="$PROJECT_ID" >/dev/null 2>&1 ||
  gcloud iam service-accounts create "$SA_NAME" --project="$PROJECT_ID" \
    --display-name='Respaldo de código Kalai'

gcloud iam workload-identity-pools describe "$POOL" --location=global --project="$PROJECT_ID" >/dev/null 2>&1 ||
  gcloud iam workload-identity-pools create "$POOL" --location=global --project="$PROJECT_ID"

# Solo el workflow de respaldo, ejecutado desde main en repos de la organización.
gcloud iam workload-identity-pools providers describe "$PROVIDER" \
  --workload-identity-pool="$POOL" --location=global --project="$PROJECT_ID" >/dev/null 2>&1 ||
  gcloud iam workload-identity-pools providers create-oidc "$PROVIDER" \
    --workload-identity-pool="$POOL" --location=global --project="$PROJECT_ID" \
    --issuer-uri='https://token.actions.githubusercontent.com' \
    --attribute-mapping='google.subject=assertion.sub,attribute.repository=assertion.repository' \
    --attribute-condition="assertion.repository_owner == '$ORG' && assertion.ref == 'refs/heads/main' && assertion.job_workflow_ref.startsWith('$ORG/github-wf/.github/workflows/backup-drive.yml@')"

PROJECT_NUMBER=$(gcloud projects describe "$PROJECT_ID" --format='value(projectNumber)')
POOL_PATH="projects/$PROJECT_NUMBER/locations/global/workloadIdentityPools/$POOL"

for repo in "${REPOS[@]}"; do
  gcloud iam service-accounts add-iam-policy-binding "$SA_EMAIL" --project="$PROJECT_ID" \
    --role=roles/iam.workloadIdentityUser \
    --member="principalSet://iam.googleapis.com/$POOL_PATH/attribute.repository/$ORG/$repo" >/dev/null

  # El plan Free no comparte variables de organización con repos privados.
  gh variable set GDRIVE_WIF_PROVIDER -R "$ORG/$repo" --body "$POOL_PATH/providers/$PROVIDER"
  gh variable set GDRIVE_SERVICE_ACCOUNT -R "$ORG/$repo" --body "$SA_EMAIL"
  gh variable set GDRIVE_BACKUP_FOLDER_ID -R "$ORG/$repo" --body "$FOLDER_ID"
  echo "OK $repo"
done

echo
echo "Falta un paso manual: en la Unidad compartida, agregar como 'Colaborador'"
echo "(puede subir, no borrar) a: $SA_EMAIL"
