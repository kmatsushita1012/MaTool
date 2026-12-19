# MaTool 開発ガイド

MaTool は祭典・町・屋台の現在位置と行動経路を扱う iOS アプリと、その API を管理するリポジトリです。
開発時のルールは [AGENTS.md](../AGENTS.md) を参照してください。

## 案件別設計書

案件ごとの要件・実装設計・未確定事項は [projects/（案件別設計書）](projects/README.md) にまとめます。開発ガイド・テスト手順とは分けて管理します。

## 構成

| 場所 | 役割 |
| --- | --- |
| `iOSApp/` | SwiftUI・TCA による iOS アプリ |
| `Backend/` | AWS Lambda / API Gateway 用の Swift API |
| `Shared/` | 両者で共有するモデル・通信データ型・検証ロジック |
| `MaTool.xcworkspace` | アプリと Swift パッケージをまとめたワークスペース |
| `.github/workflows/` | テスト・デプロイの定義 |
| `ci_scripts/` | Xcode Cloud 用の設定生成処理 |

`Shared/Package.swift` と `Backend/Package.swift` の Swift tools version は 6.2 です。
iOS アプリの deployment target は iOS 18.0、Backend パッケージの対象は macOS 15 以降です。
依存関係と対応 OS の正確な設定は、各 `Package.swift` と `iOSApp/MaTool.xcodeproj/project.pbxproj` を参照してください。

## アーキテクチャとデータの流れ

### iOS

- `Presentation/`: SwiftUI の View と TCA の Feature。表示状態・操作・画面遷移を扱います。
- `Application/`: 起動、認証、祭典・参加町の選択、データ取得・更新などのユースケースを扱います。
- `Domain/`: アプリ固有の型、入力データ、エラーを定義します。
- `Data/`: HTTP、認証、位置情報、広告、UserDefaults など外部 I/O を扱います。
- 依存注入には `swift-dependencies` を使います。

`Data/Fetcher/` の DataFetcher は `HTTPClient` 経由で API を呼び出します。取得・更新結果は Application の UseCase が `AppState` に反映します。
アプリ内にローカルデータベースはなく、祭典・町・ルートなどのデータはメモリ上で保持されます。祭典と参加町の選択など、再起動後も必要な設定は UserDefaults に保存します。

設計方針はクリーンアーキテクチャ、TCA、可能な限り AppState を SSOT にすることです。
`AppState` は祭典・地区・ルートの実行時データをまとめ、TCA の `@Shared` で Feature 間に共有します。画面遷移や読み込み状態は `RootFeature` などの TCA State が保持します。

### Backend

`Infrastructure/APIGateway` → `Application`・認証ミドルウェア → `Router` → `Controller` → `Usecase` → `Repository` → `DataStore` の順に処理します。

- `Infrastructure/`: Lambda イベントと API 応答の変換、ルーティング基盤、認証ミドルウェア。
- `Router/`: HTTP メソッド・パスと Controller の対応。
- `Controller/`: パラメータ・本文の読み取りと応答生成。
- `Usecase/`: 権限、公開範囲、更新可否、データ整合性の判断。
- `Data/Repository/`: モデルと保存レコードの変換、データ単位の取得・更新。
- `Data/Database/`: DynamoDB 接続、エンコード・デコード、クエリ処理。
- `Data/Auth/`: Cognito による認証・アカウント操作。

Backend はレイヤードアーキテクチャを採用します。共有モデルは `Shared` にあり、Backend 固有のレイヤーと分離しています。

## モデルと重要な仕様

- `Festival` に `District`・`Period`・`Checkpoint`・`HazardSection` が属します。
- `District` に `Performance` と屋台の位置 `FloatLocation` が属します。
- `Route` は町と期間を参照し、`Point` と `RoutePassage` を持ちます。
- `FestivalPack`・`DistrictPack`・`RoutePack` は関連データをまとめて送受信する型です。
- `LaunchFestivalPack` と `LaunchDistrictPack` は初期表示に必要なデータをまとめて返します。

### 起動・選択・同期

1. `RootSceneView` が起動アクションを送り、`RootFeature` から `LaunchSceneUseCase` を呼びます。
2. 保存済みの祭典・参加町を UserDefaults から読み、`SceneDataFetcher` が起動用 Pack を API から取得します。
3. 祭典が未設定ならオンボーディングを表示します。保存済みの対象が見つからない場合は選択を解除し、一時的な通信エラーでは保存済み選択を維持します。
4. 取得した Pack は `AppState` に反映され、画面 Feature は共有状態を読み書きします。祭典・地区・ルートの選択や編集後の更新も、対応する UseCase が API 応答を `AppState` に反映します。

`AppState` はメモリ上の実行時状態です。アプリ内のローカル永続化やオフライン用データベースはありません。HTTPClient は公開 GET の応答にサーバーが指定した HTTP キャッシュ方針を適用します。

### 公開範囲・整合性

- ユーザー権限は `guest`、`headquarter(festivalId)`、`district(districtId)` です。
- Bearer トークンがある場合は認証ミドルウェアで確認します。不正なトークンは 401 になります。
- ルートの公開範囲は `admin`・`route`・`all`。`admin` は対象の町・祭典の管理者に限定し、
  `route` は権限のない閲覧者への応答から時刻を除きます。
- `District.isEditable == false` の町では、ルートの追加・更新・削除を拒否します。
- Pack 更新時は子要素の祭典 ID・町 ID・ルート ID と、親の ID の整合性を検証します。
- ルート保存時は地点の不要な時刻を除去し、地点・通過エリアを再採番して検証します。
- 位置情報の一般公開時間は、同日の期間の最早開始時刻の30分前から最遅終了時刻までです。
  時間外の位置情報閲覧は、その町自身の管理者に限ります。

実際の判定は Backend の各 Usecase と `Usecase/LocationPublicAccess.swift`、地点の検証は
`Shared/Sources/Validation/Point+Validation.swift` を参照してください。

## API

パス定義は `Backend/Sources/Router/`、本文の型は `Shared/Sources/Pack/Pack.swift`、
クエリの解釈は各 Controller が正本です。

| 対象 | 主なエンドポイント |
| --- | --- |
| ヘルスチェック | `GET /health` |
| 祭典 | `GET /festivals`、`GET・PUT /festivals/:festivalId` |
| 祭典の起動データ | `GET /festivals/:festivalId/launch` |
| 町 | `GET・POST /festivals/:festivalId/districts`、`GET・PUT /districts/:districtId` |
| 町の管理 | `PUT /districts/:districtId/core`、`POST /districts/:districtId/reissue` |
| 町の起動データ | `GET /districts/:districtId/launch`、`GET /districts/:districtId/launch-festival` |
| 期間 | `GET・POST /festivals/:festivalId/periods`、`GET・PUT・DELETE /periods/:periodId` |
| ルート | `GET・POST /districts/:districtId/routes`、`GET・PUT・DELETE /routes/:routeId` |
| 位置情報 | `GET /festivals/:festivalId/locations`、`GET・PUT・DELETE /districts/:districtId/locations` |

応答は JSON です。成功時は 200、本文が不要な場合は `{}` を返します。
エラー本文には `message` と `localizedDescription` が入ります。
`Date` は iOS と Backend の双方で Unix 秒として送受信します。

API ごとの `Cache-Control`、認証別の保存方針、位置情報の公開境界は
[HTTP キャッシュ方針](http-cache-policy.md)を参照してください。HTTPClient は認証付き GET と明示更新で
URLCache を迂回し、書込み成功後は対象URLのキャッシュだけを無効化します。

## ローカル設定

### iOS

以下の環境変数を用意し、リポジトリルートで `./.github/scripts/generate_ios_xcconfig.sh` を実行します。

- `MATOOL_API_BASE_URL`
- `MATOOL_USER_GUIDE_URL`
- `MATOOL_CONTACT_URL`

`iOSApp/Config/Debug.xcconfig` と `Release.xcconfig` が生成され、アプリにもリソースとして組み込まれます。
Debug の広告にはテスト ID を使います。Release の広告 ID を指定する場合は
`MATOOL_ADMOB_APP_ID`、`MATOOL_PUBLIC_MAP_INTERSTITIAL_AD_UNIT_ID`、
`MATOOL_PUBLIC_MAP_BANNER_AD_UNIT_ID` をすべて設定します。

認証用の `iOSApp/amplifyconfiguration.json` は利用する環境のものを配置してください。
`amplifyconfiguration.example.json` は形式の参照用です。設定値や秘密情報はコミットしません。

### Backend

`COGNITO_USER_POOL_ID` と `COGNITO_TEST_EMAIL` はプロセスの環境変数、またはローカル開発時の `Backend/.env` から読み取ります。Lambda では関数に設定した環境変数だけを使い、`.env` は成果物へ含めません。
実環境へアクセスする検証では、その環境に対する AWS 認証・権限も必要です。

独自広告 API は、既存の `IMAGE_UPLOAD_BUCKET` と `IMAGE_PUBLIC_BASE_URL` に加えて次を読み取ります。

- `ADVERTISEMENT_MAX_STORES_PER_OWNER`（省略時10）と `ADVERTISEMENT_IMPRESSION_TOKEN_SECRET`（32 UTF-8 bytes 以上）
- `APP_STORE_BUNDLE_ID`、Production 用 `APP_STORE_APP_ID`。`APP_STORE_ENVIRONMENT` はBackendデプロイWorkflowが `release-backend` を `production`、`main` と `backend/*` を `sandbox` としてLambdaバージョンへ注入します。
- `APPLE_ROOT_CA_CERTIFICATES_BASE64`（Apple Root CA DER 証明書を Base64 化し、複数はカンマ区切り）
- 協賛商品は `SPONSORSHIP_PRODUCT_ID_SILVER_SINGLE` / `SPONSORSHIP_PRODUCT_ID_SILVER_ANNUAL`、Gold と Platinum も同じ形式の6変数で設定できます。未設定時は `sponsorship.{silver|gold|platinum}.single` と `.annual` を使用します。
- App Store Connect の商品 ID に対応する `STORE_CREDIT_PRODUCT_ID_500` と `STORE_CREDIT_PRODUCT_ID_1000`
- 通報通知先 SNS Topic の `ADVERTISEMENT_REPORT_TOPIC_ARN`

`APP_STORE_ENVIRONMENT` 以外は Lambda の環境変数または `Backend/.env` に設定します。広告主が `custom:role` を書き換えられない Cognito App Client 設定、通報先 SNS 購読、API Gateway の基本スロットリングも運用側で設定してください。運営停止・解除は、専用 IAM ロールで `scripts/moderate-store` を実行します。

## テストと動作確認

通常のテストターゲットは `SharedTests`、`BackendTests`、`iOSAppTests` です。
Swift Testing（`import Testing`）を使い、ソースとテストを1ファイル対1ファイルで対応させます。
対象ソースの `Sources/` からの相対ディレクトリを、同じモジュールの `Tests/` 配下に再現します。

例: `iOSApp/Sources/Data/Client/HTTPClient.swift` → `iOSApp/Tests/Data/Client/HTTPClientTests.swift`。
同じソースのテストを機能名ごとに別ファイルへ増やさず、対応するテストファイルにまとめます。
モック・共通ヘルパーは検証ケースとは分けて管理します。

- build・test・起動は XcodeBuildMCP を使います。
- iOS は iPhone シミュレータを指定し、`iOSAppTests` スキーム（`iOSApp.xctestplan`）でテストします。
- Shared / Backend は My Mac で `SharedTests` / `BackendTests` スキームと対応するテストプランを選びます。
- `BackendBootstrap` は初期データ投入・マイグレーション用の別ターゲットです。通常の検証では実行しません。
- iOS の実装後は `iOSApp` スキームで iPhone シミュレータに起動し、sim-use で対象画面へ移動します。
  対象の操作を実行し、スクリーンショットと UI 情報で最終状態を確認します。起動だけでは検証完了にしません。
- Backend の実装変更では実際の入口を呼び、応答と副作用を確認します。
- iOS と Backend の同時変更時の開発環境・一時 URL の扱いは AGENTS.md に従います。

## Swift 品質チェック

Swift の品質ツールは `.swift-tools.env` に固定したバージョンを使います。初回だけリポジトリルートで
`make install-swift-tools` を実行してください。ツール本体は無視対象の `.tools/` に保存されます。
macOS では固定バージョンの Swift と Xcode Command Line Tools、Linux では同じ Swift バージョンが必要です。

| コマンド | 内容 |
| --- | --- |
| `make format` | Backend・Shared・iOSApp の Swift ソース、テスト、Package.swift を整形 |
| `make format-staged` | ステージ済み Swift ファイルを自動整形し、整形結果をステージ |
| `make format-check` | Formatter の差分を検査 |
| `make lint` | 固定ルールの SwiftLint を全対象へ実行 |
| `make check` | リポジトリ規約、アーキテクチャ検査、検査器のテスト、SwiftLint、Formatter を実行 |
| `make install-hooks` | この worktree の Git pre-commit hook を有効化 |

pre-commit hook はステージ済み Swift ファイルを自動整形してから、ステージ済みツリーに `make check` 相当の
検査を実行します。部分ステージした変更はステージ内容と作業ツリーを個別に整形し、未ステージの変更を保ちます。
CI の `Swift quality checks` は全 PR で同じ検査を行い、
変更パスに依存する既存テストジョブとは独立しています。main のブランチ保護ではこのチェックを必須にします。

アーキテクチャ検査は Swift の字句構造を追跡し、レイヤー別の import・既知の型参照・呼び出し、
テストとソースの対応、重複テスト名、テストダブルの配置を検査します。コメントや文字列内の記述は
コードとして扱いません。検査対象の依存や名前を別の形に隠す変更、責務の意味的な妥当性、実行時の
動作、画面の見た目は静的検査だけでは判定できないため、通常のコードレビューとテストで確認します。
違反を除外・抑制する既存例外や基準スナップショットは設けません。
購入処理は既存の条件付き更新とトランザクションを維持するため、`PurchaseRepository` に限り
Database の transaction operation を利用します。他の Repository は汎用 `DataStore` のみに依存します。

## CI と配布

`.github/workflows/` の定義が実際の実行条件です。

- main 向け PR は変更パスに応じてテストします。Shared の変更時は3モジュールを検証します。
- `Swift quality checks` は全 PR で独立して実行し、main の必須ステータスチェックにします。
- 現行のテスト workflow は Xcode 26.6 を指定しています。
- `backend/**`・`main`・`release-backend` への push は Backend のデプロイ workflow を起動します。
- `release-ios` への push は iOS の配布 workflow を起動し、配布成功後にアプリのバージョンに対応するタグを設定します。
