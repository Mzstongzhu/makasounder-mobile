# 在线服务与 DEMO 服务端说明

本软件在线功能（曲库、搜索、流式播放、下载、上传审核、歌词版本/点赞/上传）使用下述公开的 HTTP `/api/*` 协议。**本仓库不包含服务端实现，也不运营任何服务器**；你可以按此协议自行实现服务端，或用于对接你自己搭建的服务。

> ⚠️ **安全警告（与 `DISCLAIMER.md` 一致）**
> 仅用于测试的 DEMO 服务端存在明显安全缺陷：账号密码与 Token 以明文/弱保护方式存储在本地文件，无 HTTPS、无限流、无并发与备份保障，上传文件缺少生产级校验。请仅在可信局域网或本机测试使用，**不要使用你在其他网站用过的密码，不要把端口暴露到公网，不要用于真实生产环境**。正式运营请自行实现加固过的后台（HTTPS、密码哈希、访问控制、限流与备份）。

---

## 1. 服务端约定

需要 Python 3（无第三方依赖）或任何能实现下述 HTTP 接口的后端。

启动参数约定：`--port` 监听端口（默认 8080），`--music` 曲库目录。`--music` 目录下的音频文件会被曲库扫描，同名 `.lrc` 会作为歌词回退返回（曲目没有上传过歌词版本时，`/api/lyrics/{id}` 会回退到服务端曲库目录的同名 `.lrc`）。

## 2. 配置手机端

1. 确保手机与服务器在同一网络，可访问 `http://<服务器IP>:<端口>/api/ping`。
2. 打开 MAKASOUNDER → **设置**：
   - 填写服务器地址，例如 `http://192.168.1.10:18080`（Android 模拟器访问宿主机可用 `http://10.0.2.2:18080`；iOS 模拟器可用 `http://127.0.0.1:18080`）。
   - 点击“测试连接”，应提示连接成功。
   - 公共/测试曲库可免登录搜索播放；上传音乐、上传歌词、点赞需要先“注册”或“登录”。
3. 在 **曲库** 页点击“刷新”获取全部曲目（每页 100 首，可翻页；点按条目会把整库载入播放列表并开始播放）。
4. 在 **搜索** 页输入关键词后点击“搜索”，可“流式播放”或“下载并加入列表”。
5. 在 **上传** 页选择本地音频，点击“提交审核”（上传后进入待审核，需服务端管理员审核通过才出现在曲库）。
6. 播放在线曲目时，**歌词** 页的“版本”可查看/切换/点赞服务器歌词版本，“上传”可提交当前歌词为新版本。

> 为便于连接局域网自建服务器，Android 版已在 `AndroidManifest.xml` 的 `<application>` 上开启 `android:usesCleartextTraffic="true"`，iOS 版在 `Info.plist` 中设置了 `NSAllowsArbitraryLoads = true`。明文 HTTP 存在被窃听风险，公网部署请务必在前面加 HTTPS 反向代理并关闭明文允许。

## 3. 客户端使用的接口

| 方法 | 路径 | 说明 |
| --- | --- | --- |
| GET | `/api/ping` | 测试连接 |
| POST | `/api/register` | 注册（JSON：`username`、`password`） |
| POST | `/api/login` | 登录，返回 `token`、`username` |
| GET | `/api/search?q=` | 搜索曲目；`q` 为空时返回整个曲库 |
| GET | `/api/stream/{id}` | 流式播放 |
| GET | `/api/download/{id}` | 下载音频 |
| GET | `/api/lyrics/{id}` | 默认歌词（点赞最多优先，同赞取最早上传） |
| GET | `/api/lyrics/{id}/versions` | 歌词版本列表 |
| GET | `/api/lyrics/{id}/v/{vid}` | 指定版本歌词 |
| GET | `/api/artwork/{id}` | 封面 |
| POST | `/api/lyrics/upload` | 上传歌词（JSON：`track`、`content`） |
| POST | `/api/lyrics/like` | 点赞/取消点赞（JSON：`track`、`version`），返回最新 `likes` |
| POST | `/api/upload` | 上传音乐（请求体为文件字节，`X-Filename` 头为文件名） |

需要登录的接口通过请求头 `Authorization: Bearer <token>` 携带 Token。

## 4. 联调自测

`android/test/OnlineSelfTest.java`（纯 Java，无需 Android 设备）覆盖了上述全部接口及下载缓存复用、独立播放副本、歌词回退、点赞排序等逻辑。构建与运行示例：

```bash
# 1) 准备测试曲库目录 /tmp/mks_server/music（放入 mp3 + 同名 .lrc + 一个 flac）
# 2) 启动你自己的测试服务端（实现上述 /api/* 协议，监听 18080）
# python3 your_server.py --port 18080 --music /tmp/mks_server/music

# 3) 编译并运行（需 JDK 8+）
mkdir -p /tmp/mkcore
javac -encoding UTF-8 -source 8 -target 8 -d /tmp/mkcore \
  android/app/src/main/java/com/makasounder/mobile/core/*.java android/test/CoreSelfTest.java
javac -encoding UTF-8 -source 8 -target 8 -cp /tmp/mkcore -d /tmp/mkcore android/test/OnlineSelfTest.java
java -cp /tmp/mkcore CoreSelfTest          # 46 通过 / 0 失败
java -cp /tmp/mkcore OnlineSelfTest        # 20 通过 / 0 失败
```

> 联调测试会注册随机用户、上传歌词与音乐；重复运行前请清空服务端的 `users.json`、`lyrics/`、`uploads/` 或换用全新的 `--music` 数据目录，避免上一轮数据影响歌词版本数量断言。
