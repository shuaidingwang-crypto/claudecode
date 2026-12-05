# Readiness

自己的每日准备度（0–10），用 Apple Watch 写进健康 app 的数据计算。iPhone app 加主屏 / 锁屏小组件。

## 装到手机上

需要 Mac、Xcode 15 以上、iOS 17 以上的 iPhone。

```sh
brew install xcodegen
cd Readiness
# 编辑 project.yml：BUNDLE_PREFIX 改成你自己的反向域名，DEVELOPMENT_TEAM 填你的 Team ID
xcodegen
open Readiness.xcodeproj
```

在 Xcode 里选你的 iPhone，⌘R 运行。首次打开点「连接健康」，把四项读取权限都打开。然后长按锁屏添加「准备度」小组件。

模拟器里没有健康数据，要真机才算得出分数。单元测试（⌘U）模拟器可以跑。

免费的 Apple ID 签出来的 app 7 天后会失效，需要重新运行一次。App Groups 和 HealthKit 后台推送在免费账号下能不能用我没核实过，如果签名报错，先在 project.yml 里删掉对应的 entitlement 试试。

## 每天怎么用

1. 早上解锁手机后，手表数据同步到健康 app，app 会在后台重新计算，然后推送一条通知
2. 点开，先凭感觉给自己打 1–10 分，打完才显示算出的分数（避免被分数带偏）
3. 锁屏小组件在打分前显示「?」，打分后显示分数

## 算法（v1）

每一项都换算成相对你自己基线的偏离（正数 = 比平时好），加权平均：

```
score = clamp(round(5 + 2 × Σ wᵢzᵢ / Σ wᵢ), 0, 10)
```

| 分项 | 计算 | 权重 |
|---|---|---|
| HRV | 过去 24 小时 SDNN 均值，取 ln 后和前 60 天日均值做 z-score，限制在 ±3 | 0.45 |
| 静息心率 | 最新一条，和之前 60 天做 z-score，取负（越低越好） | 0.25 |
| 睡眠 | Apple Watch 记录的睡着时长减 7.5 小时，限制在 −2 到 +1 | 0.20 |
| 训练负荷 | ACWR = 7 天 / 28 天日均活动能量；0.8–1.3 不扣分，超出上限每 0.1 扣 0.4（最多 −2），低于下限每 0.1 扣 0.2（最多 −1） | 0.10 |

- HRV 或静息心率至少要有 14 天基线才出分
- 缺数据的分项不参与计算，剩下的权重重新归一
- 分档沿用 Apple 的：0–1 Recover，2–4 Pace yourself，5–7 Ready，8–10 Go for it

权重是估计值，不是从数据里拟合出来的。用 2–4 周后，从右上角导出 `readiness.csv`（每天的分项 z 值和你的主观分），对主观分做回归来重新定权重，改 `ReadinessEngine.Config.weights` 即可。

### 已知局限

- Apple Watch 的 HRV 是 SDNN，采样时间不固定，噪声比 Oura、Whoop 的夜间连续 rMSSD 大
- 早上读到的静息心率通常是昨天的，有一天滞后
- 活动能量只是训练负荷的粗略代理，力量训练会被低估
