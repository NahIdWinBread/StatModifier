# StatContainer

Roblox向けの状態補正クラス（Luau / Rojo / Wally）。加算・乗算・優先度付き上書き、上限・下限、タグ、Pause/Resume、期限付きソースを扱います。

## 配置

`src/shared/StatContainer` は Rojo で `ReplicatedStorage.Packages.StatContainer` にマップされます。通常プロジェクトでは `default.project.json`、Studioテスト用には `dev.project.json` を使います。

```lua
local StatContainer = require(game.ReplicatedStorage.Packages.StatContainer)

local stats = StatContainer.new({
	Attack = { base = 10, min = 0, max = 999 },
})
stats:Apply("Rage", {
	{ stat = "Attack", kind = "Add", value = 5 },
	{ stat = "Attack", kind = "Mul", value = 1.5 },
}, { duration = 10, tags = { "Buff" } })

print(stats:Get("Attack")) -- 22.5
stats:Destroy()
```

公開APIと仕様は [`StatModifire.md`](StatModifire.md) を参照してください。

## テスト

テストは外部のテストフレームワークを使わず、Luauの`assert`で実行します。

```bash
rojo build dev.project.json -o StatModifierTests.rbxlx
```

生成した`StatModifierTests.rbxlx`をRoblox Studioで開いてPlayを押すと、`ServerScriptService.RunTests`が各specを実行します。期限付きソースのspecでは、`Scheduler._deps`にテスト用の時計とHeartbeatを設定しています。
