#!/usr/bin/env bash
# SHEET MASTER 無料体験の中継サーバーを Google Cloud Run に置く(Google Cloud Shell で実行する)
#
#   使い方(Cloud Shell に1行ずつ貼り付ける):
#     git clone -b sheet-master-v5-0-0 https://github.com/shu39a-lang/amada-laser-dxf.git
#     cd amada-laser-dxf && bash deploy-trial-relay.sh
#
#   途中で聞かれるもの(初回だけ。2回目からは保存済みのものを使う):
#     1) Claude の APIキー(事業用。sk-ant- で始まる)
#     2) Apple DeviceCheck の鍵(.p8 の中身を貼り付け)と、その Key ID
#     3) Apple の Team ID(10桁)
set -euo pipefail

PROJECT="${PROJECT:-sheet-master-e2aa0}"
REGION="asia-northeast1"
SERVICE="sheet-master-trial"
ACCOUNT="sheet-master-trial-relay"
SEC_KEY="sheet-master-anthropic-key"
SEC_DC="sheet-master-devicecheck-key"
SEC_SESSION="sheet-master-trial-session-secret"

echo "プロジェクト: $PROJECT(違うときは PROJECT=プロジェクトID bash deploy-trial-relay.sh)"
gcloud config set project "$PROJECT" >/dev/null
gcloud services enable run.googleapis.com cloudbuild.googleapis.com artifactregistry.googleapis.com \
  secretmanager.googleapis.com firestore.googleapis.com --quiet

# 回数を記録する Firestore(無ければ作る)
if ! gcloud firestore databases describe --database='(default)' >/dev/null 2>&1; then
  gcloud firestore databases create --database='(default)' --location="$REGION" --type=firestore-native --quiet
fi

if ! gcloud iam service-accounts describe "$ACCOUNT@$PROJECT.iam.gserviceaccount.com" >/dev/null 2>&1; then
  gcloud iam service-accounts create "$ACCOUNT" --display-name "SHEET MASTER trial relay"
fi
SA="$ACCOUNT@$PROJECT.iam.gserviceaccount.com"
gcloud projects add-iam-policy-binding "$PROJECT" --member "serviceAccount:$SA" --role roles/datastore.user --quiet >/dev/null

has_secret() { gcloud secrets versions list "$1" --filter='state=ENABLED' --format='value(name)' 2>/dev/null | grep -q .; }
make_secret() { gcloud secrets describe "$1" >/dev/null 2>&1 || gcloud secrets create "$1" --replication-policy automatic; }

make_secret "$SEC_KEY"
if ! has_secret "$SEC_KEY"; then
  read -r -s -p "Claude の APIキー(画面には出ません): " K; echo
  [[ "$K" == sk-ant-* ]] || { echo "sk-ant- で始まるキーではありません。中止します" >&2; exit 1; }
  printf '%s' "$K" | gcloud secrets versions add "$SEC_KEY" --data-file=-; unset K
fi

make_secret "$SEC_DC"
if ! has_secret "$SEC_DC"; then
  echo "Apple DeviceCheck の鍵(.p8 ファイルの中身)を貼り付けてください。"
  echo "-----BEGIN PRIVATE KEY----- から -----END PRIVATE KEY----- までを貼り、Enter を押します。"
  P8=""
  while IFS= read -r line; do
    P8+="$line"$'\n'
    [[ "$line" == *"END PRIVATE KEY"* ]] && break
  done
  [[ "$P8" == *"BEGIN PRIVATE KEY"* ]] || { echo "鍵の形ではありません。中止します" >&2; exit 1; }
  printf '%s' "$P8" | gcloud secrets versions add "$SEC_DC" --data-file=-; unset P8
fi

make_secret "$SEC_SESSION"
if ! has_secret "$SEC_SESSION"; then
  openssl rand -hex 32 | tr -d '\n' | gcloud secrets versions add "$SEC_SESSION" --data-file=-
fi

for s in "$SEC_KEY" "$SEC_DC" "$SEC_SESSION"; do
  gcloud secrets add-iam-policy-binding "$s" --member "serviceAccount:$SA" --role roles/secretmanager.secretAccessor --quiet >/dev/null
done

DC_KEY_ID="${DC_KEY_ID:-}"
DC_TEAM_ID="${DC_TEAM_ID:-}"
[[ -n "$DC_KEY_ID" ]] || read -r -p "DeviceCheck の Key ID(10桁): " DC_KEY_ID
[[ -n "$DC_TEAM_ID" ]] || read -r -p "Apple の Team ID(10桁): " DC_TEAM_ID

gcloud run deploy "$SERVICE" --region "$REGION" --source trial-relay --allow-unauthenticated \
  --service-account "$SA" \
  --set-secrets "ANTHROPIC_API_KEY=$SEC_KEY:latest,DC_PRIVATE_KEY=$SEC_DC:latest,SESSION_SECRET=$SEC_SESSION:latest" \
  --set-env-vars "DC_KEY_ID=$DC_KEY_ID,DC_TEAM_ID=$DC_TEAM_ID,TRIAL_SESSIONS=8,DAILY_LIMIT_USD=${DAILY_LIMIT_USD:-5},MONTHLY_LIMIT_USD=${MONTHLY_LIMIT_USD:-50},GOOGLE_CLOUD_PROJECT=$PROJECT" \
  --max-instances 1 --concurrency 40 --memory 512Mi --timeout 900 --quiet

URL=$(gcloud run services describe "$SERVICE" --region "$REGION" --format 'value(status.url)')
echo
echo "動作確認: $(curl -fsS "$URL/health")"
echo
echo "=============================================="
echo " 中継サーバーのアドレス: $URL"
echo " このアドレスを Claude に伝えてください(キーは伝えないでください)"
echo "=============================================="
