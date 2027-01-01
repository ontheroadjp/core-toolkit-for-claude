---
name: quality-benchmark
description: Toolkit の比較版を指定して quality-benchmark を手動で起動すると、呼び出し元 repo の直前の完了実装と、指定版で隔離再実装した結果を比較する。機械評価と任意の匿名 AI 審査に対応する。
---

通常の運用規約を参照する場合は Codex では `.codex/commands/<name>.md`、Claude では `.claude/commands/<name>.md` を使う。比較版の指示は CLI が指定 SHA から取り出す。

1. 呼び出し元で repo を確定。Codex なら次を使い、Claude では .codex を .claude に替える。配布リンク、ローカルの比較 ref、信頼済みイメージがなければ停止。インストールや pull はしない。

```bash
repo=$(git rev-parse --show-toplevel)
skill=$(realpath -e "$repo/.codex/skills/quality-benchmark/SKILL.md")
kit=$(dirname "$(dirname "$(dirname "$(dirname "$skill")")")")
test -f "$kit/scripts/quality_benchmark/__main__.py"
benchmark() { (cd "$kit" && python3 -B -m scripts.quality_benchmark "$@"); }
benchmark --help
docker image ls --no-trunc
```

2. 最後の完了記録のローカル利用と原文を含む実験保存を許可された場合だけ準備。out は repo 外の新規パス。例の ref は利用者指定値、image は確認した sha256 ID。独立した Python assert 検査がなければ --test を省き、判定不能とする。言語は案件に合わせる。記録欠損、要件変更、実効設定不明、main 進行時は停止。別案件へ遡らない。原文を復元する場合だけ別許可を得て --restore-stdin に当該入力 JSON を渡し記録済みハッシュと照合。全ログを探索しない。

```bash
out="$HOME/.local/state/benchmark-$(date +%s)"
# 元依頼と base から必要性と安全性を確認したソースだけを --source で列挙する。A の変更から選ばない。
# 互換 ref の SHA と抽出指示全文をローカル表示する。自動検査だけでは意味の一致を判定できない。
benchmark prepare --repo "$repo" --out "$out" --allow-local --ref v0.1.0 --image "$image" --language py --source app.py --test "$check"
benchmark preflight --out "$out"
```

3. manifest の対象・送信範囲（依頼、補足、元コード、指示、操作結果）、資産・除外、機微情報や解答混入の有無、同一モデルと推論、共通検査をローカルで確認。不明なら送信禁止。A は固定 main、起動ゼロ。B は最大8 exec、各180秒、入力各48 KiB、再試行なし。内部要求・トークン・利用枠・料金は保証しない。**B 再送の明示承認後だけ**表示済みの B 承認値を b に指定。公式 Codex CLI 0.180.0 のファイル式 ChatGPT ログイン必須。更新失敗時は停止し利用者側で正規の更新を行う。

```bash
# 利用者が表示された SHA・指示全文に解答混入がないと確認し、その内容で B を承認した場合だけ
# Guidance の値を g に指定する。表示の欠落や判断不能時は停止し、自動承認しない。
benchmark run --out "$out" --reviewed-guidance "$g" --approve "$b"
benchmark check --out "$out"
benchmark report --out "$out"
```

4. 保存済み B に check と report は何度でも実行可。匿名の両差分、変更前コード、依頼と検査結果の送信は**独立審査1 exec の別承認後だけ**。check が示す審査承認値を j に指定する。

```bash
benchmark evaluate --out "$out" --approve "$j"
benchmark report --out "$out"
```

同じ out で再開。予約後の応答不明、設定不一致、改変では停止し予約を消さない。report.md と summary.json で品質と効率を分けて伝える。GitHub 操作、通知、親の並列計画・レビューは再現しない。
