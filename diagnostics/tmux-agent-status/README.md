# tmux-agent-status 診断ディレクトリ（一時的）

> **この `diagnostics/tmux-agent-status/` は一時的な調査用ディレクトリである。** 原因が判明して修正が入ったら、このディレクトリと `components/hooks/tmux-agent-status.sh` の `debug_log`、関連するテスト・docs・`.gitignore` の行を削除する（issue #543）。

## 調べていること

**症状:** 複数の tmux window を開いているとき、ある window のエージェント（window index 4）が、別の window（window index 0）の AI 状態アイコン（window 名の先頭の 🔵 ✅ 🔔 💬 ⏳）を書き換えた。

どのエージェント（Claude Code / Codex）で起きたかは、報告時点で本人が覚えていない。

## これまでに分かったこと

### 再現できた仕組み

`components/hooks/tmux-agent-status.sh` は `TMUX_PANE` があるときだけ `tmux ... -t "$TMUX_PANE"` で対象ペイン（= その window）を指定する。`TMUX_PANE` が空だと `-t` が付かず、`tmux rename-window` は「いま閲覧中の window」を対象にする。このため、別の window を見ている間に hook が `TMUX_PANE` なしで動くと、閲覧中の window のアイコンが書き換わる。独立した tmux サーバー（`tmux -S <一時ソケット>`）で、`TMUX_PANE` を外すと閲覧中の window だけが書き換わることを再現済み。

### 通常の起動では `TMUX_PANE` は正しく渡される（再現しなかったケース）

独立した tmux サーバーに window を2つ作り、各 window で hook に `TMUX_PANE` を記録させて確認した。

| 対象 | 結果 |
|---|---|
| Claude Code（`claude -p`、2 window） | 各 window のペイン ID が正しく渡された |
| Codex `exec`（2 window） | 別々のペイン ID が1回ずつ記録された |
| Codex 対話 TUI（2 window、別プロジェクト） | それぞれのペイン・プロジェクトの hook に、正しいペイン ID が渡された |

補足:

- 動作中の Codex の `app-server` デーモン（常駐の子プロセス）は、起動時のペインの `TMUX_PANE` を環境変数に持つ。共有デーモンの影響を疑ったが、上のテストでは hook に各セッションのペインが渡され、固定される現象は確認できなかった。
- Codex は hook に渡す環境変数を絞っており、`TMUX_PANE` は渡るが、親シェルで設定した任意の変数は渡らない。
- Codex のプロジェクト内 `.codex/hooks.json` は、未信頼のプロジェクトでは読まれない。テストでは `-c` で hook を渡し、`--dangerously-bypass-hook-trust` を使った。
- 発生時点の tmux 構成は確認できていない（window 4 は調査時点で存在しなかった）。

### 実環境で `TMUX_PANE` が空だったのか、別の値だったのかは未確認

## 残る仮説

1. エージェントが `TMUX` だけを持ち `TMUX_PANE` を持たない状態で起動された（`TMUX_PANE` が空）。閲覧中の window（今回は window 0）が書き換わる症状と一致する。
2. `TMUX_PANE` が、そのエージェントのペインではない値になっていた（別ペインの値を引き継いだ起動経路）。
3. 同じ window の複数ペインでエージェントを動かしており、window 名（= アイコン）を共有していた。
4. このスクリプト以外のツールが window 名を書き換えている。

このログは 1 と 2 を区別するために入れた。3 と 4 はログに現れる window とプロセスの情報から判断する。

## 診断ログの使い方

有効化は、エージェントを起動する環境で次を設定する（tmux 内の hook から見える環境変数でなければならない）。

```bash
export TMUX_AGENT_STATUS_DEBUG=1
```

- 設定がなければ何も書かず、挙動は変わらない。
- このディレクトリが存在しないと何も書かない（`debug_log` はディレクトリを作らない）。
- 書き込み先は、スクリプトの実体（symlink を解決したパス）から見た `diagnostics/tmux-agent-status/debug.log`。toolkit の symlink 経由で呼ばれても toolkit 本体のディレクトリに書く。
- `debug.log` は `.gitignore` で除外されている。約100KB を超えると古い行から切り詰める。

### ログ1行の読み方

```text
ts=2026-12-12T14:40:00+0900 tmux_pane=%5 target_pane=%5 target="4:work (@4)" ppid=12345 parent="claude" cwd="/path/to/project" arg="auto" emoji="✅"
```

| キー | 意味 |
|---|---|
| `ts` | 記録時刻 |
| `tmux_pane` | hook が受け取った `TMUX_PANE`。空なら `<unset>` |
| `target_pane` | `-t` に指定したペイン。指定しなかったときは `none`（= 閲覧中の window を書き換える経路） |
| `target` | 実際に書き換わる window（`index:name (window_id)`） |
| `ppid` / `parent` | hook を起動した親プロセスの PID とコマンド名 |
| `cwd` | hook の作業ディレクトリ（どのプロジェクトのエージェントかの手がかり） |
| `arg` / `emoji` | スクリプトに渡された引数と、実際に付けるアイコン |

### 判定の見方

- `tmux_pane=<unset>` かつ `target_pane=none`: 仮説 1。アイコンが書き換わった window は、エージェントが動いていた window ではなく、閲覧中の window。
- `tmux_pane` の値があるのに、`target` がエージェントの動いている window と違う: 仮説 2。そのペイン ID が実際にどの window にあるかを、`tmux list-panes -a -F '#{pane_id} #{window_index} #{window_name}'` で突き合わせる。
- `target` が同じ window を指していて、複数のエージェントが同じ window にいる: 仮説 3。
- ログに現れない書き換えがある: 仮説 4。このスクリプト以外が window 名を変えている。

## 修正案の候補（原因確定後に判断する）

- `TMUX_PANE` が空のときは何もしない（誤った window を書き換えるより、更新しないほうが安全）。
- `TMUX_PANE` が空のとき、親プロセスをたどり `tmux list-panes -a -F '#{pane_pid} #{pane_id}'` と照合して、自分のペインを割り出す。
- 仮説 2 が原因なら、値の妥当性（そのペイン内で動いているプロセスか）を確かめる必要がある。割り出し方が変わるので、上の候補は鵜呑みにしない。

## 削除条件

原因を特定し、修正を入れた PR がマージされたら、次を削除する。

- `diagnostics/tmux-agent-status/`（このディレクトリ）
- `components/hooks/tmux-agent-status.sh` の `debug_log` と関連コメント
- `tests/hooks/test-tmux-agent-status.sh` の診断ログ関連テスト
- `.gitignore` の `diagnostics/tmux-agent-status/*.log`
- docs の診断ログ関連の記述
