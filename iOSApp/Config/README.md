# Debugログイン設定

1. `./.github/scripts/generate_ios_xcconfig.sh` で通常の設定ファイルを生成します。
2. `iOSApp/Config/Debug.xcconfig` を開き、使う権限のIDとパスワードを直接設定します。
3. `iOSApp` のDebug構成でビルドします。

設定キーは `FESTIVAL_ADMIN_ID` / `FESTIVAL_ADMIN_PASSWORD`、`DISTRICT_ADMIN_ID` / `DISTRICT_ADMIN_PASSWORD`、`ADVERTISER_ID` / `ADVERTISER_PASSWORD` です。両方の値がある権限だけメニューに表示されます。

生成されたxcconfigはGit管理対象外です。Release構成にはログイン情報を設定しません。
