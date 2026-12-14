# agy/install_for_agy.sh

Antigravity のグローバルスキル、フック、および CLI ステータスラインを設定する。対象リポジトリへの toolkit コマンド、スクリプト、テンプレートの配置は `install.sh` が担当する。

- スクリプトの親 checkout を既定の toolkit とする。`--toolkit-dir`、`--config-dir`、`--cli-dir` で参照先を指定できる。
- スキル、フック、CLI 設定の既存 JSON を検証し、更新内容を作ってから各ファイルを一時ファイル経由で置き換える。`--dry-run` は書き込みを省く。
- JSON 設定の symlink や内容の異なる既存アダプターを検出した場合は書き込み前に停止する。フックグループは配布設定と同じハンドラを単位に更新し、手動追加分を保持する。
- 既存の `statusLine` と専用パスの既存ファイルを優先する。設定もファイルも空いている場合は `core-toolkit-statusline.sh` とその呼び出しを追加する。アンインストール時には設定値、補助スクリプトの内容を照合する。

根拠: [agy/install_for_agy.sh](../../../agy/install_for_agy.sh)
