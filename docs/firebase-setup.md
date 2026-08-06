# Firebase 部署 + Web Push 配置手册

把 InkPal Monitor 的仪表盘部署到 Firebase Hosting，数据存 Realtime Database，错误超阈值时通过 Web Push 推到 iOS。分析仍在 Mac 上跑，Mac 分析完把结果推到云端。

## 架构一图

```
Mac App ──(每小时无头分析)──► 本地 runs/<id>.json
   │
   ├─(gcloud SA OAuth token)─► RTDB /runs/<id>        ◄── 网页 REST GET 渲染（手机可看）
   └─(同一 token, 超阈值)─────► FCM v1 ──► iOS PWA 推送 ◄── 网页写自己的 token 到 /pushTokens
```

数据写入与推送都由 Mac App 用 gcloud 服务账号临时 token 完成，无需 Cloud Function、无需 Blaze 付费计划。

## 一、Firebase 侧（一次性）

1. 建 Firebase 项目，开启 **Realtime Database**、**Hosting**、**Cloud Messaging**。
2. Cloud Messaging → Web 配置 → 生成 **Web Push 证书（VAPID 公钥）**，复制公钥。
3. 注册一个 **Web App**，复制 web 配置（apiKey / authDomain / projectId / messagingSenderId / appId / databaseURL）。
4. 建一个**服务账号**（IAM），授予 `Firebase Realtime Database Admin` + `Firebase Cloud Messaging API Admin`（或直接 Editor），下载 JSON 密钥。

## 二、本机 gcloud（一次性）

```bash
# 激活服务账号，让 App 能用它换取 OAuth token（与现有 webmeldev@gmail.com 互不干扰）
gcloud auth activate-service-account --key-file=/path/to/<sa>.json

# 安装 Firebase CLI
npm i -g firebase-tools && firebase login
```

> 服务账号 JSON 私钥不要提交到仓库（`.gitignore` 已忽略 `*serviceaccount*.json`）。

## 三、填配置

- **`web/firebase-config.js`** —— 从模板复制并填写（此文件已 gitignore，真实值不入库）：
  ```bash
  cp web/firebase-config.example.js web/firebase-config.js
  ```
  填入 `firebase.*`、`vapidPublicKey`，并设一个 `dashboardPassword`（网页访问口令，⚠️ 仅 UI 遮挡，见文末安全说明）。
- **`.firebaserc`** —— 把 `default` 改成你的 Firebase 项目 id。
- **App → Settings → Cloud sync & push** —— 打开开关，填：
  - Realtime Database URL（同 `databaseURL`）
  - Firebase project id
  - Service account email
  - Dashboard URL（部署后的 Hosting 地址，推送点开会跳到这里）
  - Error threshold（一条记录里错误总数达到该值即推送）

## 四、部署

```bash
firebase deploy --only hosting,database    # 部署页面 + RTDB 安全规则
```

## 五、手机接推送（关键）

iOS 的 Web Push **只对「添加到主屏幕」的 PWA 生效**，Safari 普通标签页收不到：

1. 手机 Safari 打开 Hosting 地址 → 输入访问口令。
2. 分享 →「添加到主屏幕」。
3. **从主屏图标打开**（不是 Safari）→ 允许通知。
4. 回 Mac 点 `Analyze now`，制造一条超阈值记录即可验证推送（可临时把 Error threshold 调到 1）。

## RTDB 安全规则（`database.rules.json`）

```json
{ "rules": {
    "runs":       { ".read": true,  ".write": false },
    "pushTokens": { ".read": false, ".write": true }
} }
```

`/runs` 公开可读、仅服务账号（管理员 token 绕过规则）可写；`/pushTokens` 网页可写自己的 token、仅 Mac 可读。

## 安全说明

网页口令是**客户端遮挡**：`/runs` 公开可读，抓包或直连 RTDB 地址可绕过。若要真正鉴权，需改用 Firebase Auth（当前范围外）。低成本折中：把 runs 存到一个不可猜的路径键下再加一层混淆。
