#!/usr/bin/env bash
# Збирає презентацію з docs/slides/wp1..wp5.md у docs/slides/deck.md (Marp).
# Рендер:  npx @marp-team/marp-cli docs/slides/deck.md --pdf
set -euo pipefail
ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
OUT="$ROOT/docs/slides/deck.md"

{
  cat <<'EOF'
---
marp: true
paginate: true
title: SecureBox
---

# SecureBox
Безпечне мультитенантне сховище файлів на AWS

Cloud Infrastructure and Security · фінальний проєкт

EOF
  # Порядок розповіді: проблема -> архітектура (WP1) -> IAM (WP3, WP2) -> дані/DR (WP4) -> моніторинг/автоматизація (WP5)
  for wp in wp1 wp3 wp2 wp4 wp5; do
    f="$ROOT/docs/slides/$wp.md"
    if [[ -f "$f" ]]; then
      printf '\n---\n\n'
      # прибираємо власний front matter пакета, якщо є
      awk 'NR==1 && /^---$/ {fm=1; next} fm && /^---$/ {fm=0; next} !fm' "$f"
    else
      printf '\n---\n\n# %s\n\n_(слайди ще не додано)_\n' "${wp^^}"
    fi
  done
  cat <<'EOF'

---

# Обмеження Learner Lab і prod-версія
- LabRole замість окремих ролей → least-privilege у `policies/target/`
- Немає Organizations → SCP як документ у `policies/scp/`
- CloudTrail → S3, аудит застосунку → CloudWatch Logs

---

# Висновки
EOF
} > "$OUT"
echo "зібрано: $OUT"
