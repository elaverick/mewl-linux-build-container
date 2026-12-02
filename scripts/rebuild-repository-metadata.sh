#!/usr/bin/env bash
#
# Rebuild DNF repository metadata from the RPMs currently published in the
# Mewl Linux BaseOS S3 bucket.
#
# Required environment:
#   AWS_ACCESS_KEY_ID
#   AWS_SECRET_ACCESS_KEY
# Optional environment:
#   AWS_SESSION_TOKEN
#   AWS_DEFAULT_REGION (defaults to eu-west-2)
#   MEWL_BASEOS_BUCKET (defaults to mewl-linux-repo-baseos)
#   MEWL_REPO_WORKDIR (defaults to /tmp/mewl-baseos-repo)
#
set -euo pipefail

readonly REGION="${AWS_DEFAULT_REGION:-eu-west-2}"
readonly BUCKET="${MEWL_BASEOS_BUCKET:-mewl-linux-repo-baseos}"
readonly REPO_DIR="${MEWL_REPO_WORKDIR:-/tmp/mewl-baseos-repo}"
readonly REPODATA_DIR="${REPO_DIR}/repodata"

if [[ -z "${AWS_ACCESS_KEY_ID:-}" || -z "${AWS_SECRET_ACCESS_KEY:-}" ]]; then
    echo "ERROR: AWS_ACCESS_KEY_ID and AWS_SECRET_ACCESS_KEY must be set." >&2
    exit 2
fi

for command_name in curl unzip dnf createrepo_c rpm; do
    if ! command -v "${command_name}" >/dev/null 2>&1; then
        echo "ERROR: Required command '${command_name}' is missing from the build image." >&2
        exit 2
    fi
done

if ! command -v aws >/dev/null 2>&1; then
    echo "Installing AWS CLI v2..."
    curl --fail --silent --show-error --location \
        "https://awscli.amazonaws.com/awscli-exe-linux-x86_64.zip" \
        --output /tmp/awscliv2.zip
    unzip -q /tmp/awscliv2.zip -d /tmp
    /tmp/aws/install --update
    rm -rf /tmp/aws /tmp/awscliv2.zip
fi

echo "Synchronising RPMs from s3://${BUCKET}/ into ${REPO_DIR}..."
rm -rf "${REPO_DIR}"
mkdir -p "${REPO_DIR}"
aws s3 sync "s3://${BUCKET}/" "${REPO_DIR}/" \
    --exclude "*" --include "*.rpm" --no-progress --region "${REGION}"

rpm_count=$(find "${REPO_DIR}" -type f -name '*.rpm' -print | wc -l)
if [[ "${rpm_count}" -eq 0 ]]; then
    echo "ERROR: No RPMs were downloaded; refusing to generate empty metadata." >&2
    exit 1
fi

echo "Found ${rpm_count} RPM package(s)."
echo "Generating repository metadata..."
createrepo_c --no-database "${REPO_DIR}"

if [[ ! -s "${REPODATA_DIR}/repomd.xml" ]]; then
    echo "ERROR: createrepo_c did not produce repodata/repomd.xml." >&2
    exit 1
fi

metadata_count=$(find "${REPODATA_DIR}" -maxdepth 1 -type f -name '*.xml.gz' -print | wc -l)
if [[ "${metadata_count}" -eq 0 ]]; then
    echo "ERROR: No compressed XML metadata payloads were generated." >&2
    exit 1
fi

echo "Metadata generation succeeded."
find "${REPODATA_DIR}" -maxdepth 1 -type f -printf '%f (%s bytes)\n' | sort
