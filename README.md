# 松果绘图 · ai2image

> 一款自由接入任意 AI 图像服务的 Android 创作工作台 —— 文生图、图生图、换装写真与整套电商出图工具集于一身。厂商中立、开箱即用：只需在手机上填入任意 OpenAI 兼容接口的地址与密钥，即可获得一套完整的掌上 AI 绘图方案。

![Flutter](https://img.shields.io/badge/Flutter-3.50.1-blue) ![Dart](https://img.shields.io/badge/Dart-3.14-green) ![Android](https://img.shields.io/badge/Android-arm64%20only-512BD8) ![APK](https://img.shields.io/badge/APK-24.2MB-success)

---

## 项目简介

松果绘图将专业级 AI 图像创作能力浓缩至移动端，围绕真实创作场景梳理出六大工作流，从灵感迸发到批量出图一气呵成：

| 模块 | 能力 |
|------|------|
| **文生图** | 一句话生成佳作：21:9 ～ 1:1 多比例画幅、清晰度档位、批量生成，支持手动精调与智能提示词增强 |
| **图生图** | 以图启思：多张参考图配合提示词精准控画，支持拍照与相册随手取材 |
| **换装写真** | 七槽位（人脸 / 上衣 / 裤子 / 鞋子 / **姿势白模** / 场景 / 光影）自由组合；真实衣物入自建**服饰库**后可无限复用，内置精选场景、光影与姿势白模素材，开箱即选 |
| **AI 工坊** | 电商创作利器：套图批产（主图 / 卖点 / 场景 / 细节）、A+ 详情页长图拼接、服饰穿戴、爆款复刻、带货图文 |
| **生成记录** | 佳作不丢失：结果本地留存、提交时间 / 耗时统计、失败一键重试；支持按功能筛选、详情展开与「再次生成」参数回填 |
| **模型配置** | 多渠道精细管理：一键拉取模型、别名命名、默认生图模型指定，配置可导出导入、换机无缝迁移 |

### 设计亮点

- **厂商中立** —— 不绑定任何服务商。凡兼容 OpenAI 图像协议（`/v1/images/generations`、`/v1/images/edits`）的接口皆可接入，模型列表一键同步。
- **后台任务队列** —— 提交即入队，锁屏 / 切应用不丢任务，完成后自动归档历史，创作节奏不被打断。
- **智能图像规范化** —— HEIC / WebP / BMP / TIFF 等格式自动转换，超大图智能瘦身后再上传，大幅降低接口报错与中断概率。
- **数据主权归你** —— 密钥、服饰库、历史与作品仅存于手机本地，除你所配置的 API 渠道外不经过任何服务器。

### 界面预览

| 文生图 | 换装写真 |
|-------|---------|
| ![文生图](screenshots/app-01-文生图.png) | ![换装写真](screenshots/app-02-换装写真.png) |

| 我的 | 生成记录 |
|-----|---------|
| ![我的](screenshots/app-03-我的.png) | ![生成记录](screenshots/app-04-生成记录.png) |

| 模型配置 | 系统日志 |
|---------|---------|
| ![模型配置](screenshots/app-05-模型配置.png) | ![系统日志](screenshots/app-06-系统日志.png) |

## 工程结构

```
lib/
├── main.dart                 # 入口
├── theme.dart                # 全局配色 / 字号
├── models/                   # ApiChannel / AiModel / GenRecord / GenTask / Wardrobe
├── providers/app_state.dart # 全局状态（渠道配置、生成、历史、服饰库）
├── services/                 # api_service（OpenAI 兼容协议）、storage_service、gen_task_service
├── widgets/                  # 复用组件（按钮行、chips、图片查看器、确认弹窗等）
└── pages/
    ├── home_shell.dart       # 底部 4 tab + 顶栏
    ├── txt2img / img2img     # 文生图 / 图生图
    ├── my_page / log_page    # 我的（菜单）/ 系统日志
    ├── history_page          # 生成记录（筛选 / 详情 / 再次生成）
    ├── api_config_page       # 模型配置
    └── v2/
        ├── makeover_page     # 换装写真（7 槽位 + 白模库）
        ├── wardrobe_page     # 服饰库管理
        └── ecommerce… / aplus… / outfit… / replica… / promo…  # AI 工坊 5 场景
```

## 环境部署（开发者从源码构建）

| 依赖 | 版本 | 说明 |
|------|------|------|
| Flutter | **3.50.1**（stable，Dart 3.14） | <https://flutter.dev>，配置 `flutter` 至 PATH |
| JDK | **17**（17.0.21+） | 工程 Java / Kotlin 目标为 JVM 17 |
| Android SDK | build-tools **36.0.0** | 设置 `ANDROID_HOME` 或写入 `android/local.properties` |
| 磁盘 | 约 10 GB | Flutter / Gradle 缓存所需 |

**⚠️ 构建路径必须为纯英文（ASCII）**：Android Gradle Plugin 拒绝含中文的工程路径，请先将源码复制至 ASCII 路径再构建。

## 打包指南

```powershell
# 1. 将本工程同步至 ASCII 工作区（如 E:\songguo_huitu；切勿直接在中文路径构建）
robocopy . E:\songguo_huitu /MIR /XD build .dart_tool .gradle .idea /NFL /NDL

# 2. 进入工作区，拉取依赖
cd E:\songguo_huitu
flutter pub get

# 3. 打包 release APK（单架构 arm64，体积约 24MB）
flutter build apk --release --target-platform android-arm64
#   → 产物：build\app\outputs\flutter-apk\app-release.apk

# 4.（可选）签名校验
& "$env:ANDROID_HOME\build-tools\36.0.0\apksigner.bat" verify --print-certs build\app\outputs\flutter-apk\app-release.apk
```

**首次构建常见问题**

- `GeneratedPluginRegistrant 找不到 FilePickerPlugin`：本工程已在 `android/build.gradle.kts` 内置修复（为未自带 Kotlin 插件的库统一补齐 KGP 与 JVM 17），一般不会遇到；若升级 AGP 后复现，请检查该 `subprojects` 配置块是否完好。
- 日志乱码：中文 Windows 下先执行 `chcp 65001` 再构建，便于阅读错误信息。
- 版本号：以 `pubspec.yaml` 的 `version: x.y.z+n` 为准（n 即 Android versionCode）。

## 快速上手

1. **安装** —— `软件包/` 目录提供已签名安装包 [`松果绘图-1.5.11-release.apk`](./软件包/松果绘图-1.5.11-release.apk)（arm64，约 26MB，签名 `CN=SongGuo Huitu`），下载后传至手机安装（首次需允许「安装未知来源」）；或按下方「打包指南」自行构建。
2. **接入服务** —— 「我的 → 模型配置 → ＋ 新增」→ 填写服务名、API 地址（OpenAI 兼容，如 `https://xxx/v1`）与密钥 →「检测模型」勾选所需生图模型 →「测试连接」→ 保存。
3. **开始创作** —— 选择文生图 / 图生图 / 换装写真，输入提示词（可一键增强），点击开始生成。任务在后台排队执行，历史记录随时可查。
4. **备份迁移** —— 「模型配置 → 配置备份」可导出 / 导入全部渠道配置（含密钥，请妥善保管）。

**升级安装**：历版 APK 使用同一签名（`CN=SongGuo Huitu`），直接覆盖安装即可无缝保留数据。

**从本仓库克隆后重新签名构建**：仓库不含签名密钥。发布自己的版本时，在 `android/` 下新建 `key.properties`（已被 `.gitignore` 排除）：

```properties
storeFile=songguo-release.jks
storePassword=<你的密钥库密码>
keyAlias=<你的别名>
keyPassword=<你的别名密码>
```

构建脚本会自动读取该文件启用 release 签名；未提供时仍可构建 debug 与未签名 release。

## 安全与限制

- **本仓库不含任何密钥**：API 密钥仅以明文保存于安装后手机的应用数据目录，源码与构建产物中均无密钥；仓库已排除签名密钥（`*.jks`）与本地配置。
- 生成内容由所配置的上游模型产出，可能包含不适宜内容或与预期不符之处。
- 生成将消耗上游 API 额度；参考图会发送至你所配置的 API 服务，请知悉。
- 服饰库、历史记录仅存手机本地，卸载应用即随之清除。

## License

本仓库代码仅供学习与自用。
