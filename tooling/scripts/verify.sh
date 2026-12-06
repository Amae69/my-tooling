#!/usr/bin/env bash

# Verification script for setup.sh installations

GREEN='\033[0;32m'
RED='\033[0;31m'
NC='\033[0m'

total=0
passed=0
failed=0

check_tool() {
  local tool=$1
  local cmd=${2:-$1}

  total=$((total + 1))

  if command -v "$cmd" >/dev/null 2>&1; then
    echo -e "${GREEN}✓${NC} $tool"
    passed=$((passed + 1))
  else
    echo -e "${RED}✗${NC} $tool"
    failed=$((failed + 1))
  fi
}

check_compose() {
  total=$((total + 1))
  if docker compose version >/dev/null 2>&1; then
    echo -e "${GREEN}✓${NC} Docker Compose"
    passed=$((passed + 1))
  else
    echo -e "${RED}✗${NC} Docker Compose"
    failed=$((failed + 1))
  fi
}

echo "Verifying Setup Script Installations"
echo "===================================="
echo ""

echo "Core System Tools:"
check_tool "curl"
check_tool "wget"
check_tool "git"
check_tool "jq"
check_tool "python3"
check_tool "less"
check_tool "rsync"
check_tool "unzip"
check_tool "tar"
check_tool "ripgrep" "rg"
check_tool "fzf"
echo ""

echo "Shell & Terminal:"
check_tool "zsh"
check_tool "neovim" "nvim"
check_tool "starship"
check_tool "zoxide"
check_tool "bat"
check_tool "eza"
check_tool "vivid"
echo ""

echo "Containers & Kubernetes:"
check_tool "Docker" "docker"
check_compose
check_tool "Helm" "helm"
check_tool "Kustomize" "kustomize"
check_tool "kubectl"
check_tool "k9s"
check_tool "kubecolor"
check_tool "Trivy" "trivy"
check_tool "Lazygit" "lazygit"
check_tool "AWS CLI" "aws"
check_tool "SOPS" "sops"
echo ""

echo "Automation & CI/CD:"
check_tool "Ansible" "ansible"
check_tool "pre-commit" "pre-commit"
check_tool "GitHub CLI" "gh"
check_tool "yq"
check_tool "Terraform Linter" "tflint"
check_tool "terraform-docs"
echo ""

echo "Version Managers:"
check_tool "tfenv"
check_tool "tgenv"
check_tool "terraform"
check_tool "terragrunt"
echo ""

echo "===================================="
echo "Summary: Total=$total Passed=$passed Failed=$failed"
echo ""

if [ "$failed" -eq 0 ]; then
  echo -e "${GREEN}✓ All tools verified successfully!${NC}"
  exit 0
else
  echo -e "${RED}✗ $failed tool(s) missing - run ./scripts/setup.sh${NC}"
  exit 1
fi
