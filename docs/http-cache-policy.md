# HTTPキャッシュ方針

Backend は API ごとに `Cache-Control` を返します。保存を許可するのは匿名 GET のうち、鮮度の上限を決められる公開データです。認証付き応答、複合応答、購入・広告などの変化が速い応答、エラーは保存しません。

## 有効期間

| データ | 匿名応答の最大期間 | 方針 |
| --- | ---: | --- |
| Festival一覧・詳細、District詳細 | 12時間 | 選択・基本情報の変更反映に半日まで許容する。 |
| District一覧 | 1時間 | 参加状態や公開対象の変更を反映しやすくする。 |
| Route一覧・詳細 | 1時間 | 時刻・公開状態がイベント中に変更される。 |
| FloatLocation一覧・詳細 | 60秒 | 位置配信を短時間で反映する。公開開始・終了境界まで60秒未満なら境界までの残り秒数を使う。 |
| その他のGET | 保存しない | 認証依存、複合データ、短時間で変化する情報を再利用しない。 |

キャッシュ可能な応答には `Cache-Control: private, max-age=N` を返します。認証応答・エラー応答・保存対象外の応答には `Cache-Control: private, no-store` を返します。認証で表現が変わるAPIには `Vary: Authorization` を返します。

## GET API別の応答

| API | 匿名応答 | 認証付き応答 | 補足 |
| --- | --- | --- | --- |
| `GET /health` | `private, no-store` | — | 稼働状態を毎回確認する。 |
| `GET /festivals` | `private, max-age=43200` | — | Festival一覧。 |
| `GET /festivals/:festivalId` | `private, max-age=43200` | — | Festival詳細。 |
| `GET /districts/:districtId` | `private, max-age=43200` | — | District詳細。 |
| `GET /festivals/:festivalId/districts` | `private, max-age=3600` | `private, no-store` | Districtの参加状態で内容が変わるため `Vary: Authorization` を付ける。 |
| `GET /routes/:routeId` | `private, max-age=3600` | `private, no-store` | Routeの公開範囲・時刻が認証で変わるため `Vary: Authorization` を付ける。 |
| `GET /v2/districts/:districtId/routes` | `private, max-age=3600` | `private, no-store` | `year` の指定を含む。認証による公開範囲の違いを `Vary: Authorization` で分ける。 |
| `GET /festivals/:festivalId/locations` | `private, max-age=min(60, 公開境界までの秒数)` | `private, no-store` | `Vary: Authorization` を付ける。 |
| `GET /districts/:districtId/locations` | `private, max-age=min(60, 公開境界までの秒数)` | `private, no-store` | `Vary: Authorization` を付ける。 |
| `GET /v1/festivals/:festivalId/editions` | `private, no-store` | `private, no-store` | 本部認証が必要。成功応答に `Vary: Authorization` を付ける。 |
| `GET /v1/festivals/:festivalId/editions/:year` | `private, no-store` | `private, no-store` | 本部認証が必要。成功応答に `Vary: Authorization` を付ける。 |
| `GET /v1/districts/:districtId/route-history` | `private, no-store` | `private, no-store` | 対象Districtの認証が必要。成功応答に `Vary: Authorization` を付ける。 |
| `GET /v2/festivals/:festivalId/launch` | `private, no-store` | `private, no-store` | 異なる鮮度のデータを含む。`Vary: Authorization` を付ける。 |
| `GET /v2/districts/:districtId/launch` | `private, no-store` | `private, no-store` | 異なる鮮度のデータを含む。`Vary: Authorization` を付ける。 |
| `GET /v2/districts/:districtId/launch-festival` | `private, no-store` | `private, no-store` | 異なる鮮度のデータを含む。`Vary: Authorization` を付ける。 |
| `GET /advertisers/me/stores` | `private, no-store` | `private, no-store` | 本人の店舗一覧。`Vary: Authorization` を付ける。 |
| `GET /stores/:storeId` | `private, no-store` | `private, no-store` | 店舗所有者の応答。`Vary: Authorization` を付ける。 |
| `GET /festivals/:festivalId/stores` | `private, no-store` | `private, no-store` | 協賛・掲載状態で内容が変わる。 |
| `GET /festivals/:festivalId/advertisements/next` | `private, no-store` | `private, no-store` | 有効期限のあるimpression tokenを含む。 |
| `GET /stores/:storeId/credits` | `private, no-store` | `private, no-store` | 本人の残高。`Vary: Authorization` を付ける。 |
| `GET /stores/:storeId/purchases` | `private, no-store` | `private, no-store` | 本人の購入履歴。`Vary: Authorization` を付ける。 |
| `GET /v1/festivals/:festivalId/sponsorships` | `private, no-store` | `private, no-store` | 購入・取消で内容が変わる。 |
| `GET /v1/festivals/:festivalId/sponsorships/availability` | `private, no-store` | `private, no-store` | 購入で残数が変わる。 |
| `GET /v1/advertisers/me/sponsorships` | `private, no-store` | `private, no-store` | 本人の協賛情報。`Vary: Authorization` を付ける。 |
| `GET /v1/advertisers/me/purchases` | `private, no-store` | `private, no-store` | 本人の購入履歴。`Vary: Authorization` を付ける。 |

次の廃止APIはすべて `410 Gone` と `private, no-store` を返します。

| 廃止API |
| --- |
| `GET /festivals/:festivalId/launch` |
| `GET /festivals/:festivalId/periods` |
| `GET /districts/:districtId/launch` |
| `GET /districts/:districtId/launch-festival` |
| `GET /districts/:districtId/routes` |
| `GET /periods/:periodId` |

認証付き応答は同じURLの匿名応答と混ざらないよう `no-store` と `Vary: Authorization` を併用します。認証エラーやその他のエラー、未定義パスの404も `no-store` です。

## iOSの取得・更新

- HTTPClient は匿名GETでURLSessionの標準HTTPキャッシュを使い、鮮度はサーバーの `Cache-Control` に従います。
- Bearer token付きGETと `isCache: false` のGETはURLCacheを迂回し、`Cache-Control: no-cache, no-store` を送ります。
- 起動用の複合応答は保存しません。明示更新では位置一覧をキャッシュなしで再取得し、結果をAppStateへ反映します。
- 書込み成功時はリクエストURLと一致するキャッシュ応答だけを削除します。別URLの一覧や詳細は、それぞれの最大期間内で再利用されます。
- URLCacheはメモリ10 MiB、ディスク0です。AppStateと別の永続データ正本は設けません。

公開期間の境界判定はBackendの `LocationPublicAccess` が行います。HTTPキャッシュの再利用条件は [RFC 9111](https://www.rfc-editor.org/rfc/rfc9111.html)、iOSの `useProtocolCachePolicy` は [Apple Foundation documentation](https://developer.apple.com/documentation/foundation/nsurlrequest/cachepolicy-swift.enum/useprotocolcachepolicy) を参照してください。
