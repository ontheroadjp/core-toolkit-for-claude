#!/usr/bin/env bash
set -euo pipefail

cd "$(dirname "${BASH_SOURCE[0]}")/.."

run_tests() {
  local test_file
  for test_file in "$@"; do
    printf '\n==> %s\n' "$test_file"
    bash "$test_file"
  done
}

approval_hooks() {
  run_tests \
    tests/hooks/test-approval-hooks.sh \
    tests/hooks/test-notify-slack.sh \
    tests/hooks/test-tmux-agent-status.sh \
    tests/hooks/test-workflow-status.sh \
    tests/hooks/test-session-paths.sh \
    tests/scripts/test-verify-session-approved.sh \
    tests/scripts/test-check-delivery-snapshot.sh \
    tests/scripts/test-check-docs-sync-inputs.sh \
    tests/commands/test-workflow-contracts.sh
}

installer_tests() {
  run_tests \
    tests/install/test-local-install.sh \
    tests/install/test-global-install.sh \
    tests/install/test-setup-statusline-for-codex.sh
}

workflow_tests() {
  run_tests \
    tests/commands/test-work-multi.sh \
    tests/commands/test-work-host.sh \
    tests/commands/test-task-manager.sh \
    tests/commands/test-task-manager-parent.sh \
    tests/commands/test-playbooks-principles.sh \
    tests/scripts/test-container-worker.sh \
    tests/scripts/test-link-worktree-untracked.sh \
    tests/scripts/test-cleanup-worktree.sh \
    tests/scripts/test-cleanup-session-tmp.sh \
    tests/scripts/test-filter-generated-paths.sh \
    tests/scripts/test-read-spec.sh \
    tests/scripts/test-merge-pr.sh \
    tests/scripts/test-deliver-pr.sh \
    tests/scripts/test-check-work.sh \
    tests/scripts/test-review-pr.sh \
    tests/scripts/test-list-backlog.sh \
    tests/scripts/test-pending-log.sh \
    tests/scripts/test-require-pr-for-main.sh
}

# Not part of `all`: it needs a running Docker and builds the worker image.
docker_integration() {
  run_tests tests/scripts/test-container-worker-docker.sh
}

run_shellcheck() {
  find . -not -path "./node_modules/*" -not -path "./site/node_modules/*" -not -path "./.git/*" -iname "*.sh" -print0 \
    | xargs -0 shellcheck -x
}

site_build() (
  cd site
  npm run docs:build
)

case "${1-all}" in
  approval-hooks) approval_hooks ;;
  installer-tests) installer_tests ;;
  workflow-tests) workflow_tests ;;
  docker-integration) docker_integration ;;
  shellcheck) run_shellcheck ;;
  site-build) site_build ;;
  all)
    approval_hooks
    installer_tests
    workflow_tests
    run_shellcheck
    site_build
    ;;
  *)
    printf 'Usage: bash tests/run-ci.sh [all|approval-hooks|installer-tests|workflow-tests|shellcheck|site-build|docker-integration]\n' >&2
    printf 'docker-integration needs a running Docker and is not part of all.\n' >&2
    exit 2
    ;;
esac
