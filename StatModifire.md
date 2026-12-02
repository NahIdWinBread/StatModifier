# StatContainer 設計書

Roblox 向けシンプルなステータスモディファイアクラス(Luau / ModuleScript / OOP)

- 版: 1.0(確定版)
- 更新日: 2026-12-01
- 位置づけ: 実装に着手するための確定版。別のエージェントや担当者への引き継ぎにも、そのまま使える。

## 0. 引き継ぎサマリ

本書が設計の唯一の正である。実装は本書だけで着手できる。読む順序は 1章(要件)→ 3章(計算)→ 5章(API)→ 7章(イベント)→ 8章(エッジケース)→ 10章(モジュール構成)。9章は決定の根拠、付録Aは決定の一覧である。

### 0.1 成果物

Rojo + Git で管理する Luau のリポジトリ `stat-container`。`StatContainer` を親とするフォルダ型パッケージ(`src/`)と、Jest-Lua の spec(`tests/`)で構成する。パッケージは公開しない。

### 0.2 決定事項の要点

- **計算**: 最終値は、Override があれば最優先の1つ、なければ `(base + ΣAdd) × ΠMul`。最後に min / max で clamp する(Override も clamp)。`Mul` は負の値も可。丸めなし。
- **ソース**: `sourceId` 単位で管理する。1ソースは複数エントリ、`priority`、`tags`、`duration`、Pause 状態を持つ。同じ `sourceId` の再付与は丸ごと置き換え。
- **時間**: 期限は `os.clock()` 基準の絶対時刻。`RunService.Heartbeat` への接続はモジュール全体で1本だけ。`Pause` で効果とタイマーが止まる。`Refresh` / `Extend` で残り時間を操作できる。
- **タグ**: 付与時に `options.tags` で指定し、`GetSourceIdsByTag` で sourceId の配列を取得する(取得のみ。一括操作はなし)。
- **イベント**: `Changed` / `Applied` / `Removed` の3本。発火順は Removed → Applied → Changed。入れ子の発火はキューで順に処理する。
- **API**: `new` / `Get` / `GetBase` / `GetAddTotal` / `GetMulTotal` / `Has` / `IsPaused` / `GetRemaining` / `GetSourceIdsByTag` / `Apply` / `Remove` / `Clear` / `SetBase` / `Pause` / `Resume` / `Refresh` / `Extend` / `Destroy`。
- **構成**: `StatContainer`(init)、`Types`、`Signal`、`Calculator`(純粋関数)、`Scheduler`(共有 Heartbeat と時刻)。
- テスト: Lune を使用。`tests/*.spec.luau` を実行してコードを検証。

### 0.3 実装時の注意

- 時刻は必ず `Scheduler.now()` から取得する。`os.clock()` の直接呼び出しは禁止。
- `RunService.Heartbeat` に接続してよいのは `Scheduler` だけ。
- 5章の公開APIの名前・引数・戻り値は変更しない。`_` で始まる内部名(`_deps`、`_reset` など)は実装で調整してよい。
- 全モジュールで `--!strict` を使う。
- Roblox では `os` などの標準ライブラリが読み取り専用のため、`os.clock` 自体の差し替えには頼らない。
- 本書に書かれていない挙動は、推測で実装せず依頼者に確認する。
- 実装しないもの: ステータスの動的追加、タグによる一括操作、コンテナ全体の一括 Pause、Wally への公開(1.2章と12章)。

### 0.4 完了条件

- 3.2 の計算例(270 / Override 50 / max 200 での clamp)が spec で再現される。
- 5章の全メソッドと7章の全イベントに spec がある。
- 8章のエッジケースと3.4の全エラー条件が spec で検証される。
- 共有 Heartbeat の接続が常に最大1本であることを `Scheduler.spec` で検証する。
- テスト: Lune を使用。すべてのスペックがターミナルで通る。
- 全モジュールが `--!strict` で型エラーなしになる。

## 1. 目的と概要

バフ/デバフ(一時効果)を中心に、ステータス(HP・攻撃力など)へ補正を与え、最終値を算出するための再利用可能なクラスを提供する。サーバー/クライアントのどちらでも単独で動作し、ネットワーク同期・永続化・UI は含めない。

### 1.1 要件サマリ(確定事項)

| 項目 | 決定内容 |
| --- | --- |
| 主な用途 | バフ/デバフ(一時効果) |
| 計算方式 | 加算 → 乗算 → 上書き(固定値)の3種類 |
| 実装 | Luau、ModuleScript、OOP クラス |
| 実行環境 | サーバー/クライアント不問(クラス単体で動作) |
| 持続時間 | 時間付き・永続の両対応。残り時間の延長・リフレッシュも可 |
| 重複時の挙動 | 同一ソースIDは1つだけ。再付与で上書き |
| 上書きの競合 | priority が高いものが勝つ。同値なら最後に付与されたもの |
| ステータス定義 | 基礎値はコンストラクタで渡す。最小/最大は任意。構築後の追加・削除はなし |
| イベント | 値変化(Changed)、ソースの付与(Applied)、ソースの削除(Removed。期限切れ・置き換えを含む) |
| 乗算の合成 | 積(1.5 × 1.2 = 1.8)。負の値も可 |
| 期限切れ処理 | モジュール内で共有する Heartbeat 1本で全インスタンスの期限切れを自動処理(クラス単体で完結) |
| タグ | ソースにタグを付与でき、タグから sourceId の配列を一括取得できる(取得のみ。一括操作は含めない) |
| 一時停止(Pause) | ソース単位で Pause/Resume。停止中は効果が計算から外れ、タイマーも凍結される |
| モジュール構成 | フォルダ型パッケージ(StatContainer + Types / Signal / Calculator / Scheduler) |
- 開発・テスト: Rojo + Git。Wally は使用しない。テストは Lune で実行。

### 1.2 非目標(スコープ外)

- サーバー→クライアントのレプリケーション
- DataStore 等への永続化
- UI 表示、エフェクト/アニメーション
- タグによる一括操作(一括削除・一括 Pause・一括延長)。タグは一括取得のみ対応
- スタック数上限、効果ごとの重複ルール選択
- コンテナ全体の一括 Pause
- ステータスの動的な追加・削除(コンストラクタで渡したものだけを扱う)
- ダイミニッシングリターン(逓減)などの特殊な計算式
- Wally へのパッケージ公開(Wally は依存管理にのみ使う)

## 2. 用語

| 用語 | 意味 |
| --- | --- |
| ステータス(stat) | 名前付きの数値。例: `MaxHP`, `Attack`, `WalkSpeed` |
| 基礎値(base) | 補正を受ける前の値 |
| ソース(source) | 補正の発生元(バフ、装備、スキル等)。`sourceId` で識別する |
| エントリ(entry) | ソースが持つ個々の補正(どのステータスに、どの種類で、いくつ) |
| 種類(kind) | `Add`(加算)/ `Mul`(乗算)/ `Override`(上書き) |
| 最終値 | 全補正と上下限を適用した結果 |

## 3. 計算仕様

### 3.1 計算式

各ステータスの最終値は次の順で決まる。

1. `Override` エントリが1つ以上ある場合: 最優先の Override の値を採用する(3.3 参照)。Add/Mul は無視する(削除はされず、Override が消えれば再び効く)。
2. `Override` がない場合: `(base + ΣAdd) × ΠMul`
3. 最後に min / max が指定されていれば clamp する(Override の場合も clamp する)。

丸めは行わない(小数のまま保持する)。表示側で整形する。

補助値として、Pause 中でない有効な Add の合計 `addTotal`(なければ 0)と Mul の積 `mulTotal`(なければ 1)を個別に取得できる。どちらも Override・基礎値・clamp の影響を受けず、Override が有効な間も Add/Mul だけから算出した値を返す。`Get` の結果とは別に、UI の内訳表示(例: 「+17 / ×1.5」)などに使う。

Pause 中のソースのエントリは、Add・Mul・Override のすべてを計算から除外する。Resume すると同じ内容で再び有効になる。除外されている間も、ソース自体(sourceId・tags・連番)は保持される。

`Mul` には負の値も指定できる。積が負になると符号が反転し、0 を指定すれば結果は 0 になる。結果が範囲外になる場合は min / max で clamp する。

### 3.2 計算例

基礎値 100、ソース A が Add +20、ソース B が Add +30、ソース C が Mul ×1.5、ソース D が Mul ×1.2 の場合:

`(100 + 20 + 30) × 1.5 × 1.2 = 270`

ここへ priority 0 の Override 50 が付与されると最終値は 50 になる。max = 200 が設定されていれば Override なしの 270 は 200 に clamp される。

### 3.3 Override の競合解決

1. priority が最も高いソースの Override を採用する。
2. priority が同値の場合は、最後に付与された(付与順の連番が最大の)ものを採用する。
3. 再付与(同一 sourceId の上書き)は新規付与として連番を更新する。`Refresh` / `Extend` は連番を更新しない。

### 3.4 バリデーション

| 条件 | 挙動 |
| --- | --- |
| 未登録のステータス名を指定 | `error` |
| value が number でない / NaN | `error`(`Mul` の負値・0 は許可) |
| sourceId が空文字または string でない | `error` |
| duration が 0 以下または NaN | `error`(nil は永続) |
| entries が空 | `error` |
| tags が string の配列でない、または空文字を含む | `error`(重複するタグは1つにまとめる) |
| paused が boolean でない | `error`(nil は false) |
| コンストラクタで min が max より大きい | `error` |

エラーメッセージには関数名と原因を含め、デバッグしやすくする。

## 4. データモデル

```lua
--!strict

export type ModifierKind = "Add" | "Mul" | "Override"
export type RemoveReason = "Manual" | "Expired" | "Replaced" | "Cleared"

export type StatConfig = number | {
	base: number,
	min: number?,
	max: number?,
}

export type StatEntry = {
	stat: string,
	kind: ModifierKind,
	value: number,
}

export type ApplyOptions = {
	duration: number?, -- 秒。nil なら永続
	priority: number?, -- Override 競合用。既定 0
	tags: { string }?, -- 一括取得用のタグ。既定は空
	paused: boolean?, -- true なら Pause 状態で付与する。既定 false
}

-- 内部表現
type SourceRecord = {
	id: string,
	entries: { StatEntry },
	priority: number,
	tags: { string },
	seq: number, -- 付与順の連番(単調増加)
	duration: number?, -- 付与時/Refresh時の期間
	expiresAt: number?, -- os.clock() 基準の期限時刻。永続・Pause 中は nil
	paused: boolean,
	pausedRemaining: number?, -- Pause 中の時間付きソースの残り秒数(Resume 時に expiresAt を復元)
}
```

### 4.1 内部状態

- `_stats: { [string]: { base: number, min: number?, max: number?, value: number, addTotal: number, mulTotal: number } }` — 基礎値、上下限、キャッシュ済み最終値、有効な Add の合計(初期値 0)と Mul の積(初期値 1)
- `_sources: { [string]: SourceRecord }` — sourceId をキーとするアクティブなソース(Pause 中も含む)
- `_tagIndex: { [string]: { [string]: true } }` — タグから sourceId への逆引き。Apply/Remove/期限切れ/Clear で更新する
- `_seqCounter: number` — 連番カウンタ
- `_timedCount: number` — 動作中(Pause していない)の時間付きソースの件数。0↔1 の切り替わりで共有 Heartbeat への登録/解除を行う
- `_eventQueue` — 発火待ちの Removed / Applied / Changed。入れ子の発火を避けるためキューで順に処理する
- `Changed` / `Applied` / `Removed` — イベント(7章)
- Scheduler モジュールが保持する共有状態(インスタンスごとではない): `activeContainers`(動作中の時間付きソースを持つインスタンスの弱参照集合)と `heartbeatConn`(共有の `RunService.Heartbeat` 接続。常に最大1本)

最終値は付与・削除・基礎値変更のたびに影響を受けたステータスだけ再計算してキャッシュする。`Get` は常にキャッシュを返すので O(1)。

## 5. 公開API

モジュール配置の想定: `ReplicatedStorage/Packages/StatContainer`(フォルダ型パッケージ。10章を参照)

### 5.1 コンストラクタ

```lua
StatContainer.new(configs: { [string]: StatConfig }): StatContainer
```

```lua
local stats = StatContainer.new({
	MaxHP = { base = 100, min = 1 },
	Attack = { base = 10, min = 0, max = 999 },
	WalkSpeed = 16, -- 数値のみの省略形(上下限なし)
})
```

### 5.2 取得

| メソッド | 戻り値 | 説明 |
| --- | --- | --- |
| `Get(stat)` | `number` | 補正適用後の最終値 |
| `GetBase(stat)` | `number` | 基礎値 |
| `GetAddTotal(stat)` | `number` | 有効な Add 全体の合計。なければ 0。Override・基礎値・clamp の影響を受けない。Pause 中のソースは含まない |
| `GetMulTotal(stat)` | `number` | 有効な Mul 全体の積。なければ 1。同上 |
| `Has(sourceId)` | `boolean` | そのソースがアクティブか。Pause 中も true |
| `IsPaused(sourceId)` | `boolean` | そのソースが Pause 中か。存在しなければ false |
| `GetRemaining(sourceId)` | `number?` | 残り秒数。Pause 中は凍結された残り秒数。永続または存在しなければ nil |
| `GetSourceIdsByTag(tag)` | `{ string }` | そのタグを持つソースの sourceId の配列(付与順)。Pause 中も含む。該当なしは空配列。呼び出しごとの新しい配列で、変更しても内部状態に影響しない |

### 5.3 付与・削除

| メソッド | 戻り値 | 説明 |
| --- | --- | --- |
| `Apply(sourceId, entries, options?)` | `()` | ソースを付与する。同一 sourceId が既にある場合は、全エントリ・期間・priority・tags・Pause 状態を丸ごと置き換える(Pause 状態は `options.paused`、既定 false で決まる)。Removed(Replaced) → Applied の順にイベントを発火する |
| `Remove(sourceId)` | `boolean` | ソースを削除する(Removed、reason は Manual)。存在すれば true |
| `Clear()` | `()` | すべてのソースを削除する(ソースごとに Removed、reason は Cleared)。基礎値は維持 |
| `SetBase(stat, value)` | `()` | 基礎値を変更し再計算する |

### 5.4 時間・一時停止の操作

| メソッド | 戻り値 | 説明 |
| --- | --- | --- |
| `Pause(sourceId)` | `boolean` | ソースを一時停止する。効果(Add/Mul/Override)は計算から外れ、残り時間は凍結される。永続ソースも停止できる(効果だけが外れる)。成功なら true。存在しない、または既に停止中なら false |
| `Resume(sourceId)` | `boolean` | 一時停止を解除し、効果とタイマーを再開する。凍結した残り時間から期限を再設定する。停止中でなければ false |
| `Refresh(sourceId, duration?)` | `boolean` | 残り時間を `duration`(省略時は直近の期間)に戻す。永続ソースに duration を渡した場合は時間付きに変更する。永続ソースで duration 省略は何もせず false。Pause 中は凍結された残り時間を更新し、Pause 状態は維持する |
| `Extend(sourceId, seconds)` | `boolean` | 残り時間に seconds を加算する(負の値で短縮も可。0 以下になれば即期限切れ)。永続ソースや不存在は false。Pause 中は凍結された残り時間に加算し、Pause 状態は維持する |

### 5.5 ライフサイクル

| メソッド | 説明 |
| --- | --- |
| `Destroy()` | 共有 Heartbeat への登録を解除し(自分が最後の登録者なら接続も切断)、イベント接続を解放し、内部状態を破棄する。Removed などのイベントは発火しない。以降の呼び出しは `error` |

### 5.6 使用例

```lua
local StatContainer = require(game.ReplicatedStorage.Packages.StatContainer)

local stats = StatContainer.new({
	Attack = { base = 10, min = 0 },
})

stats.Changed:Connect(function(stat, newValue, oldValue)
	print(stat, oldValue, "->", newValue)
end)

stats.Applied:Connect(function(sourceId, tags)
	print("applied", sourceId)
end)

stats.Removed:Connect(function(sourceId, reason, tags)
	print("removed", sourceId, reason) -- Manual / Expired / Replaced / Cleared
end)

-- 10秒間 攻撃力 +5、×1.5(タグ付き)
stats:Apply("Buff_Rage", {
	{ stat = "Attack", kind = "Add", value = 5 },
	{ stat = "Attack", kind = "Mul", value = 1.5 },
}, { duration = 10, tags = { "Buff", "Combat" } })

-- 再度かけると置き換え(Removed(Replaced) → Applied の順に発火。重複スタックしない)
stats:Apply("Buff_Rage", {
	{ stat = "Attack", kind = "Add", value = 5 },
	{ stat = "Attack", kind = "Mul", value = 1.5 },
}, { duration = 10, tags = { "Buff", "Combat" } })

-- 永続の装備補正
stats:Apply("Equip_Sword", {
	{ stat = "Attack", kind = "Add", value = 12 },
}, { tags = { "Equipment" } })

-- 残り時間の延長・リフレッシュ
stats:Extend("Buff_Rage", 3)
stats:Refresh("Buff_Rage")

-- 固定値(スタン中は攻撃力0など)
stats:Apply("Debuff_Silence", {
	{ stat = "Attack", kind = "Override", value = 0 },
}, { duration = 5, priority = 10, tags = { "Debuff" } })

print(stats:Get("Attack")) -- 0(Override が優先)

-- 内訳表示用の合算値(Override の影響を受けない)
print(stats:GetAddTotal("Attack")) -- 5 + 12 = 17
print(stats:GetMulTotal("Attack")) -- 1.5

-- タグでソースを一括取得
for _, id in ipairs(stats:GetSourceIdsByTag("Buff")) do
	print(id, stats:GetRemaining(id))
end

-- Pause / Resume(効果が外れ、残り時間も凍結される)
stats:Pause("Buff_Rage")
print(stats:IsPaused("Buff_Rage")) -- true
stats:Resume("Buff_Rage")

-- Pause 状態のまま付与する
stats:Apply("Buff_Dormant", {
	{ stat = "Attack", kind = "Add", value = 20 },
}, { duration = 30, paused = true })

stats:Destroy()
```

## 6. 時間管理(期限切れ処理)

- **Heartbeat 接続はモジュール全体で1本だけ**とする。各インスタンスは自前で `RunService.Heartbeat` に接続しない。インスタンスやステータスが何個あっても接続数は増えない。
- モジュールレベルに「動作中の時間付きソースを持つインスタンスの集合」(`activeContainers`。キーは弱参照)と、共有の `heartbeatConn` を持つ。
- インスタンスは、動作中(Pause していない)の時間付きソースが 0 件から 1 件になった時に集合へ登録し、1 件から 0 件になった時(`Remove`・期限切れ・`Clear`・`Pause`・`Destroy`)に登録解除する。
- 集合が空から非空になった時に共有 Heartbeat へ接続し、非空から空になった時に切断する。動作中の時間付きソースが全インスタンスでなくなれば、コールバックは1つも動かない。
- 共有 Heartbeat の1フレームでは `os.clock()` を1回だけ取得し、登録済みの全インスタンスに同じ `now` を渡す。各インスタンスは `expiresAt <= now` のソースを収集し、まとめて削除してから影響ステータスを再計算し、Removed(Expired) と Changed を発火する。
- 期限は `os.clock()` を基準にした絶対時刻 `expiresAt` で保持する。`dt` を積算する方式は使わず、フレーム落ちやスレッドの遅延で誤差が累積しない。
- `Pause` 時は `pausedRemaining = max(0, expiresAt - os.clock())` を保存して `expiresAt` を nil にし、`Resume` 時は `expiresAt = os.clock() + pausedRemaining` に戻す。Pause 中のソースは期限切れ判定の対象外で、Heartbeat の登録にも数えない。
- `Apply` で同じ sourceId が再付与された場合は、期限と Pause 状態も含めて新しい内容で置き換える。
- `GetRemaining` は、動作中なら `max(0, expiresAt - os.clock())`、Pause 中なら `pausedRemaining`、永続なら nil を返す。
- `Destroy` で必ず集合から登録解除する(自分が最後の1つなら共有 Heartbeat も切断する)。集合のキーは弱参照にして、`Destroy` し忘れたインスタンスが GC を妨げないようにする。

## 7. イベント

値変化に加えて、ソースの付与と削除(期限切れ・置き換えを含む)を通知する。イベントは `Changed` / `Applied` / `Removed` の3本とする。

```lua
stats.Changed:Connect(function(stat: string, newValue: number, oldValue: number) end)
stats.Applied:Connect(function(sourceId: string, tags: { string }) end)
stats.Removed:Connect(function(sourceId: string, reason: RemoveReason, tags: { string }) end)
```

| イベント | 引数 | 発火タイミング |
| --- | --- | --- |
| `Applied` | sourceId, tags | `Apply` でソースが付与された時。同一 sourceId の置き換えでも、Removed(Replaced) の後に発火する |
| `Removed` | sourceId, reason, tags | ソースが消えた時。reason は `Manual`(Remove)、`Expired`(期限切れ)、`Replaced`(再付与で置き換え)、`Cleared`(Clear) |
| `Changed` | stat, newValue, oldValue | 最終値が実際に変化した時 |

- 発火順は Removed → Applied → Changed。状態の更新がすべて完了してから発火するので、ハンドラ内で `Get` / `Has` / `GetSourceIdsByTag` した値は常に整合している。
- 1回の公開メソッド呼び出し、または1フレームの期限切れ処理で複数ソースが消える場合、Removed は付与順(連番の昇順)に1つずつ発火し、Changed は変化したステータスごとに1回だけ発火する。
- 補正を付与しても最終値が変わらなければ Changed は発火しない(Applied / Removed は発火する)。
- `Pause` / `Resume` は専用イベントを持たない。最終値が変わった場合に Changed だけが発火する。
- `Destroy` はイベントを発火しない(接続を解放するだけ)。
- ハンドラ内から `Apply` / `Remove` などを呼んでも壊れないよう、入れ子の発火は内部のキューに積み、現在の発火が終わってから順に処理する。
- 外部依存を避けるため、軽量な自前 Signal(`Connect` / `Once` / `Disconnect`)を同一モジュール内に持つ。BindableEvent は使わない。

## 8. エッジケース

| ケース | 挙動 |
| --- | --- |
| 同じ sourceId を再付与 | 旧エントリ・tags をすべて置き換え。連番・期限も新規。Removed(Replaced) → Applied → Changed の順に発火 |
| Override が消えた | 保持していた Add/Mul が再び有効になる |
| 複数の Override が同 priority | 連番が大きい(後から付与)ほうが勝つ |
| 最終値が min/max 範囲外 | clamp して返す |
| `SetBase` で基礎値を変更 | 補正は維持され再計算される |
| 期限切れと Apply が同フレーム | メソッド呼び出し時にも期限切れを先に処理してから適用する(古い期限のソースが残らない)。その期限切れの Removed(Expired) も発火する |
| Pause 中のソースが Override を持つ | 計算から外れる。他の Override があればそちらが有効 |
| Pause 中のソースを Refresh / Extend | 凍結された残り時間を更新し、Pause 状態は維持する |
| Pause 中のソースを再付与(Apply) | 置き換えられ、`options.paused`(既定 false)に従う。既定では動作を再開する |
| Pause 中のソースを Remove | 通常どおり削除する(reason は Manual) |
| 未登録のタグで `GetSourceIdsByTag` | 空配列を返す |
| `Clear` | ソースごとに Removed(Cleared) を発火し、変化したステータスの Changed を発火する |
| `Destroy` 後の呼び出し | `error` |
| 期限が極端に短い(例 0.01 秒) | 次の Heartbeat で期限切れ。同一フレームで付与と削除が起きても、最終値が不変なら Changed は発火しない |

## 9. 設計上の前提(確認済み)

インタビューで明示されなかったため、次の前提を置き、レビューで確認した。4 のみ変更(Mul の負値を許可)し、ほかはすべて承認された。

1. **ソースIDの単位**: 「1ソース = 複数エントリの集合」とし、`Apply` は sourceId 単位で全体を置き換える。これにより「同一ソースIDは1つだけ」を満たしつつ、1つのバフが複数ステータス/複数種類の補正を持てる。
2. **priority の指定単位**: エントリごとではなくソースごと(`options.priority`)。
3. **Override も min/max で clamp する**。固定値でも上下限を超えない。
4. **Mul は負値を許可する**(積が負になると符号が反転する。0 も可)。
5. **丸めなし**。整数化が必要な場合は呼び出し側で処理する。
6. **未登録ステータスは `error`**(typo の早期発見を優先)。
7. **付与時に既に期限切れの扱い**: duration が正であれば必ず1回は有効になる。

### 9.1 追加機能に関する前提(確認済み)

1. **Pause オプション**: 「Pause オプション」を、`Apply` の `options.paused`(Pause 状態で付与する)と、`Pause` / `Resume` メソッドの両方で実現した。
2. **Pause 中のソース**: `Has` は true、`GetSourceIdsByTag` にも含まれる。永続ソースも Pause でき、その場合は効果だけが外れる。
3. **Refresh / Extend と Pause**: Pause 状態を変えず、凍結された残り時間だけを更新する。
4. **イベント**: 発火順は Removed → Applied → Changed。`Pause` / `Resume` に専用イベントはなく、`Destroy` はイベントを発火しない。入れ子の発火はキューで順に処理する。
5. **reason の名前**: `Manual` / `Expired` / `Replaced` / `Cleared` とした。手動削除を `Removed` ではなく `Manual` と呼ぶのは、イベント名との混同を避けるため。
6. **タグの検証**: 空文字や string 以外は `error`。同じタグの重複は1つにまとめる。タグの大文字小文字は区別する。
7. **一括取得の順序**: `GetSourceIdsByTag` は付与順(連番の昇順)で、呼び出しごとに新しい配列を返す。
8. **min と max**: コンストラクタで min > max なら `error`。

## 10. モジュール構成

フォルダ型パッケージとして、`StatContainer` を親に、`Types` / `Signal` / `Calculator` / `Scheduler` の4つの子モジュールを持つ。開発は Rojo + Git、依存管理は Wally(realm は shared。パッケージの公開予定はない)、テストは Jest-Lua とする。外部パッケージへの実行時依存は持たない。

### 10.1 ファイル構成

```text
stat-container/
├─ wally.toml
├─ default.project.json      -- ライブラリ本体
├─ dev.project.json          -- 開発・テスト用のプレース構成
├─ selene.toml / stylua.toml / .gitignore
├─ src/                      -- Rojo で ModuleScript「StatContainer」になる
│  ├─ init.luau              -- StatContainer(公開クラス)
│  ├─ Types.luau
│  ├─ Signal.luau
│  ├─ Calculator.luau
│  └─ Scheduler.luau
├─ tests/                    -- Wally パッケージには含めない
│  ├─ Calculator.spec.luau
│  ├─ Signal.spec.luau
│  ├─ Scheduler.spec.luau
│  └─ StatContainer.spec.luau
├─ Packages/                 -- wally install の出力(Git 管理しない)
└─ DevPackages/              -- Jest-Lua など(Git 管理しない)
```

### 10.2 モジュールの責務と依存

| モジュール | 公開範囲 | 責務 | 依存先 |
| --- | --- | --- | --- |
| `init`(StatContainer) | 公開 | クラス本体。付与・削除・Pause・タグ・取得・イベント発火。状態(`_stats` / `_sources` / `_tagIndex` / `_seqCounter` / `_eventQueue`)を保持する | Types, Signal, Calculator, Scheduler |
| `Types` | 公開(型のみ) | `export type` の定義。`init` が再エクスポートする | なし |
| `Signal` | 内部 | 軽量 Signal(Connect / Once / Fire / DisconnectAll / Destroy) | なし |
| `Calculator` | 内部 | 最終値・`addTotal`・`mulTotal` を求める純粋関数。状態を持たず、Roblox API に依存しない | Types |
| `Scheduler` | 内部 | 共有 Heartbeat の接続管理、`activeContainers`(弱参照)、期限切れ処理の呼び出し、時刻の取得(`now`) | `RunService` のみ |

`Scheduler` は `StatContainer` を `require` しない。登録するオブジェクトは `_expireDue(now)` メソッドを持つものとして扱い、循環依存を避ける。

### 10.3 内部モジュールのインターフェース

```lua
-- Types.luau(内部用の型は公開しない前提)
export type Contribution = {
	kind: ModifierKind,
	value: number,
	priority: number,
	seq: number,
}

export type CalcResult = {
	value: number,
	addTotal: number,
	mulTotal: number,
}

-- Calculator.luau
Calculator.compute(base: number, min: number?, max: number?, contributions: { Contribution }): CalcResult

-- Signal.luau
Signal.new(): Signal
Signal:Connect(fn): Connection
Signal:Once(fn): Connection
Signal:Fire(...)
Signal:DisconnectAll()
Signal:Destroy()

-- Scheduler.luau
Scheduler.now(): number                     -- 時刻の唯一の入口
Scheduler.register(owner: Expirable)        -- 動作中の時間付きソースが 0 → 1
Scheduler.unregister(owner: Expirable)      -- 1 → 0、または Destroy
```

`Calculator.compute` は、Pause 中でない対象ステータスの補正だけを `contributions` として受け取る。Override の選択(priority、同値なら連番)、`(base + ΣAdd) × ΠMul`、clamp をここで行い、`StatContainer` 側は結果をキャッシュして比較するだけにする。

### 10.4 公開インターフェース

- `src/init.luau` が `StatContainer` クラスを返す。型は `Types` から `export type` で再エクスポートする。
- 内部モジュール(Signal / Calculator / Scheduler)は利用側から使わない前提とし、利用者向けの説明には含めない。
- 公開イベント(`Changed` / `Applied` / `Removed`)は、型の上では `Connect` / `Once` だけを持つ読み取り用の型として公開し、`Fire` は型に出さない。
- Rojo の `default.project.json` は `src` を `StatContainer` という名前の ModuleScript に割り当てる。

```lua
local StatContainer = require(game.ReplicatedStorage.Packages.StatContainer)
type StatConfig = StatContainer.StatConfig
```

### 10.5 テスト構成(Jest-Lua)

| spec | 対象 | 主な観点 |
| --- | --- | --- |
| `Calculator.spec` | 純粋ロジック | Add / Mul / Override、priority と同値の後勝ち、clamp、負の Mul、Pause 除外後の入力 |
| `Signal.spec` | イベント基盤 | Connect / Once / Disconnect、発火中の接続・切断 |
| `Scheduler.spec` | 時間まわり | 共有 Heartbeat が常に最大1本、登録・解除での接続と切断、期限切れの呼び出し |
| `StatContainer.spec` | 公開API | 付与・削除・置き換え、タグ、Pause / Resume、Refresh / Extend、イベントの順序、検証エラー、Destroy |

### 10.8 ree によるテスト実行コマンド

プロジェクトルートにおいて、以下のコマンドで `ree` を使用したテストを実行する。

```bash
ree run --rojo default.project.json --script scripts/run-tests.server.luau


### 10.6 Wally / Rojo の設定(不要になったため削除)

```toml
[package]
name = "local/stat-container"
version = "0.1.0"
registry = "https://github.com/UpliftGames/wally-index"
realm = "shared"
description = "Roblox 向けのシンプルなステータスモディファイア(加算・乗算・上書き)"
exclude = ["tests/**", "dev.project.json", ".github/**"]

[dependencies]

[dev-dependencies]
Jest = "jsdotlua/jest@3.10.0"
JestGlobals = "jsdotlua/jest-globals@3.10.0"
```

```json
{
	"name": "StatContainer",
	"tree": { "$path": "src" }
}
```

パッケージは公開しないため、`wally.toml` の `name` は仮の `local/stat-container` とし、`wally publish` は実行しない。Wally は主に `DevPackages` への Jest-Lua の導入に使う。

### 10.7 前提と既定値

1. Wally のパッケージ名は仮の `local/stat-container` とし、公開しない。(確認済み)
3. テストは Roblox Studio 内で実行する。ヘッドレス実行と CI は対象外とする。(確認済み)
4. 全モジュールで `--!strict` を使う。(既定)
5. 開発ツールは StyLua(整形)、Selene(静的検査)、luau-lsp(型検査)を推奨する。使用は任意。(既定)
6. 公開イベントの `Fire` は型上だけ隠し、実行時には隠さない。(既定)

## 11. テスト観点

時刻と Heartbeat は `Scheduler._deps` 経由で取得し、テストでは偽の clock / heartbeat に差し替える(10.5)。すべての時刻参照は `Scheduler.now()` を通す。

- 計算: Add のみ / Mul のみ / Add+Mul(例: 270)/ Override 優先 / clamp
- 合算値: `GetAddTotal` の既定値 0、`GetMulTotal` の既定値 1、複数ソースでの合計/積、Override 中も値が変わらないこと、Pause 中のソースが含まれないこと、再付与・削除・期限切れでの更新
- Override: priority 差・同値で後勝ち・Override 解除後の復帰
- 重複: 同 sourceId の再付与で旧効果が残らない、複数ステータスの置き換え
- 時間: 期限切れで自動削除、`Refresh`、`Extend`(延長と短縮)、永続ソースでの `Refresh`/`Extend`
- Pause: Add/Mul/Override が計算から外れる、残り時間の凍結、Resume で凍結した残りから再開、永続ソースの Pause、Pause 中の `Refresh`/`Extend`、`options.paused` での付与、`Has`/`IsPaused`/`GetRemaining` の値
- タグ: 付与順の配列、未登録のタグは空配列、再付与でタグが差し替わる、`Remove`・期限切れ・`Clear` 後に結果から消える、戻り値の配列を変更しても内部に影響しない
- イベント: 値が変わる時だけ Changed、Applied / Removed の発火、reason(Manual/Expired/Replaced/Cleared)、置き換え時の発火順(Removed → Applied → Changed)、複数ステータスの一括変更、ハンドラ内からの再入、`Destroy` で発火しない
- ライフサイクル: 複数インスタンスがあっても Heartbeat 接続が1本だけであること、動作中の時間付きソースが全インスタンスでなくなった時の切断、Pause/Resume での登録と解除、`Destroy` 後の登録解除と挙動
- バリデーション: 3.4 の各エラー条件

## 12. 将来の拡張候補(今回は対象外)

- `GetBreakdown(stat)`: 各ソースの寄与を一覧するデバッグ/ツールチップ用API
- タグによる一括操作(`RemoveByTag`、一括 Pause/Resume、一括 Extend/Refresh)
- コンテナ全体の一括 Pause(`PauseAll` / `ResumeAll`)
- ステータスごとの min/max の実行時変更、`AddStat` / `RemoveStat`
- スタック数上限、効果ごとの重複ルール
- 加算方式の乗算合成(+50% と +20% を +70% とする方式)の切り替え

## 13. 次のステップ

1. リポジトリの雛形を作成(`wally.toml`、`default.project.json`、`dev.project.json`、StyLua / Selene の設定)
2. `Types` / `Signal` / `Calculator` / `Scheduler` を順に実装し、各 spec を書く
3. `StatContainer` 本体を実装し、`StatContainer.spec` で API・イベント・Pause・タグを検証する
4. 0.4 の完了条件をすべて満たすことを Roblox Studio 内で確認する

## 付録A. 決定ログ

インタビューとレビューで確定した事項の一覧。要件の根拠を確認するときに使う。

| 項目 | 決定 |
| --- | --- |
| ステータスの用途 | バフ/デバフ(一時効果) |
| 計算方式 | 加算 → 乗算 → 上書き(固定値) |
| 言語・構成 | Luau、ModuleScript、OOP クラス |
| 実行環境 | サーバー/クライアントのどちらでも動作 |
| 持続時間 | 時間付き・永続の両対応。延長・リフレッシュも可 |
| 重複 | 同一 sourceId は1つだけ。再付与で置き換え |
| 上書きの競合 | priority が高いものが勝つ。同値は最後の付与 |
| ステータス定義 | 基礎値はコンストラクタで渡す。min / max は任意。構築後の追加は不要 |
| 乗算の合成 | 積。`Mul` の負値を許可(レビューで変更) |
| 期限切れ処理 | 共有 Heartbeat 1本で自動処理 |
| priority | ソース単位 |
| Override の clamp | する |
| 丸め | なし |
| 未登録のステータス | `error` |
| 付与時の duration | 正の値なら必ず1回は有効 |
| Pause | ソース単位。効果も無効化、タイマーも停止。`options.paused` と `Pause` / `Resume` の両方 |
| タグ | 取得のみ。戻り値は sourceId の配列 |
| イベント | `Applied` / `Removed`(reason に Expired を含む)/ `Changed` |
| 再付与時のイベント | Removed(Replaced) → Applied |
| イベントの再入 | キューで順に処理 |
| Signal | 自前の軽量実装を同梱 |
| モジュール分割 | フォルダ型パッケージ(Types / Signal / Calculator / Scheduler) |
| 開発環境 | Rojo + Git。Wally は使用しない。 |
| テスト | Lune で実行。時刻と Heartbeat は `Scheduler._deps` で差し替え |
