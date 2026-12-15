# .github/workflows/shellcheck.yml

`main` への push と pull request で ShellCheck を実行する。Ubuntu runner で checkout 後に `bash tests/run-ci.sh shellcheck` を呼び、ローカル検証と同じ対象・オプションを使う。

根拠: `.github/workflows/shellcheck.yml`
