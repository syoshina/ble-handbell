# BLE Handbell

*Wireless Orchestra — Christmas Edition*

**電波を、音楽に。**

[English](README.md)

iPhone を楽器にするアプリです。BLE ビーコンの電波強度で音階を選び、軽く振ってベルを鳴らしたり、移動しながらテルミンの音を変えたりできます。Xcode からインストールして、まずは送信機なしで試せます。

| 5音モード | 8音モード |
| :---: | :---: |
| <img src="docs/screenshots/five-notes.png" width="300" alt="5音モード — ハンドベルでファ（F4）を選択中の鍵盤とRSSIグラフ"> | <img src="docs/screenshots/octave.png" width="300" alt="8音モード — ハンドベルでファ（F4）を選択中の鍵盤とRSSIグラフ"> |

## 音が鳴るまで

```text
BLE (iBeacon) → Core Location ───────┐
Mock スライダー ──────────────────────┴→ RSSI → 指数移動平均 → 境界判定（ヒステリシス）
                                         ↓                        ↓
                                    グラフ・CSV              選択中の音階
Core Motion → シェイク判定 ───────────────────────────────→ ベル発音／テルミン持続音 → スピーカー
```

RSSI が強いほど（負の dBm 値がゼロに近いほど）高い音になります。平滑化で揺れを抑え、上がるときと下がるときで切替位置をずらして境界付近の音の往復を減らします。測定と合成音の生成は端末内で完結します。反射や持ち方、人体の遮蔽で値が変わるため、正確な距離計には使えません。

## 実機にインストールする

1. iOS 16 以降の iPhone、その OS に対応する Xcode を入れた Mac、Apple Account を用意します。WirelessOrchestra.xcodeproj を開き、Xcode の Settings → Accounts でサインインします。
2. TARGETS → WirelessOrchestra → Signing & Capabilities で自動署名を有効にし、自分の Team を選びます。Bundle Identifier は自分専用の一意な逆ドメイン形式に変更します。変更は手元だけに留めてください。Git 管理対象外の App/Local.xcconfig に DEVELOPMENT_TEAM と PRODUCT_BUNDLE_IDENTIFIER を指定する方法もあります。
3. iPhone を接続し、ロックを解除して Mac を信頼します。求められたら「設定 → プライバシーとセキュリティ → デベロッパモード」を有効にして再起動します。WirelessOrchestra スキームと実機を選んで ⌘R を押します。
4. 無料の Personal Team は個人テスト用です。端末数やアプリ数に制限があり、短期間で署名の有効期限が切れるため、再ビルド・再インストールが必要です。最新条件は [Apple の比較表](https://developer.apple.com/support/compare-memberships/) で確認してください。

## 送信機なしで演奏する

初期状態の **Mock Mode** で、停止中なら「測定開始」を押します。スライダーで RSSI を変え、生値と平滑値をグラフで比較します。「ドレミファソ」は5音（C4〜G4）、「オクターブ」は8音（C4〜C5）です。ハンドベルは軽く振るか、Mock Mode の「ベルを鳴らす（疑似シェイク）」で鳴らします。テルミンは振らずに、選択中の音を鳴らし続けます。

## BLE ビーコンで演奏する

メーカーを問わず、iBeacon 形式で広告を送信できる機器を用意します。一般の BLE 広告だけを送る機器には対応していません。

1. 送信機で iBeacon 広告を有効にし、UUID・Major・Minor を確認します。複数台を使う場合は、この3値の組み合わせが重ならないようにします。
2. iPhone の Bluetooth と位置情報サービスをオンにし、「測定停止」を押して Mock Mode をオフにします。
3. 送信機と同じ UUID・Major・Minor（数値は各0〜65535）を入力し、「測定開始」を押します。使用中の位置情報、Bluetooth、モーションの許可を求められたら許可します。アプリを前面に保ち、RSSI の更新を確認します。識別子は端末に保存されるため、画面共有時は隠してください。

### Meraki AP を使う場合

Cisco・Meraki の公式アプリではありません。以下は送信機の設定例です。

1. iBeacon 広告対応の MR と設定権限を用意します。Dashboard で対象ネットワークの Wireless → Configure → IoT Radio Settings を開きます。表示名は環境により異なります。
2. Beaconing → Advertising を On にし、自分の iBeacon UUID を設定します。Major/Minor Assignment を Unique にして保存し、対象 AP への割当値を確認します。この UUID と割当値を上記の手順3で入力します。

## 音階を調整して記録する

音階数を先に選びます。設定は音階数ごとに保存する設計です。

- **Quick** は遠点、近点の順に約10秒ずつ測ります。有効な中央値の間を等分します。Mock では −70、−35 dBm で試せます。
- **Precise** は各音の地点を測ります。分布が重なれば位置を変えて再測定し、提案された境界を適用して保存します。
- **Manual** は境界を昇順に直接編集して保存します。

「測定記録とCSV」で「記録開始」を押し、演奏後に「記録停止」→「CSVを共有」で終了前に保存します。RSSI、シェイク、発音の記録は共有先に渡す前に確認してください。

## 確認範囲

開発版の iPhone 実機で Meraki AP の RSSI の継続受信とグラフ更新、模擬入力、疑似シェイク、8音モードでの実際のシェイク発音、実測に応じた音の変化、BLE 測定 CSV のイベント行を確認しました。全音の弾き分け、連続演奏、調整結果の保存、テルミンは実機確認が残っています。

公開候補は Xcode 27.2 で Mac の単体テスト（ルートで `swift test`）17件と署名なし iOS ビルドに成功しました。Simulator 起動、別アカウントでの署名、このコピーの実機インストールは未確認です。

他社製の送信機での動作は未確認です。

## ライセンス

[MIT ライセンス](LICENSE)
