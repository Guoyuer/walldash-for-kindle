# WallDash for Kindle

[English](README.en.md)

把旧 Kindle Paperwhite 4 挂在墙上，变成远处也能看清的墨水屏时钟和天气面板。WallDash 从已越狱 Kindle 的原厂书库直接启动。四页分别显示当前天气、24 小时温度和降水概率、7 天预报，以及风、紫外线、空气质量和月相等详情。

<img src="docs/dashboard.png" width="320" alt="WallDash 首页，显示时钟、当前温度和降雨提示">

## 支持范围

支持 **Kindle Paperwhite 4（第 10 代，2018）**。实测固件为 **5.18.1**。

## 安装

1. 在电脑上下载构建所需的 [固定版本组件包](https://github.com/koreader/koreader/releases/download/v2026.07.1/koreader-kindlehf-v2026.07.1.zip)，运行下列命令生成独立版。
2. 确认 Paperwhite 4 已越狱并支持书库脚本入口。把压缩包解开到 Kindle USB 盘根目录，确认有 `walldash/launch.sh` 和 `documents/WallDash.sh`。
3. 安全弹出 Kindle，接上 Wi-Fi，从原厂书库点 **WallDash**。

```sh
python tools/package_standalone.py koreader-kindlehf-v2026.07.1.zip walldash-pw4.tar.gz
```

参见[独立版说明](standalone/README.md)了解设置迁移和更新。

## 操作与电池模式

- 左右滑动翻页，轻点刷新天气，长按返回 Kindle 原厂书库。天气页闲置约 2 分钟后回到时钟页。
- 第 2–4 页右下角的齿轮可切换中文或 English、12 或 24 小时制、摄氏或华氏，以及横屏或竖屏。
- **电池模式默认开启。** 拔电后，时钟页闲置时每分钟唤醒并更新，凌晨 2:00–5:00 改为每 10 分钟。按电源键可唤醒操作约 60 秒。通常电池供电时每小时、插电时每 15 分钟自动更新天气。凌晨 2:00–5:00 两种供电状态都暂停定时天气更新。
- 在第 2–4 页的齿轮菜单可关闭电池模式。

## 天气数据与隐私

默认通过 [ip-api](https://ip-api.com/docs/api:json) 的 HTTP 接口按公网 IP 查找大致位置。预报、降水临近预报和 AQI 由 [Open-Meteo](https://open-meteo.com/) 提供并经 WallDash 整理展示。美国境内的气象站实况和预警来自 [美国国家气象局](https://www.weather.gov/documentation/services-web-api)。天气请求会向对应服务发送经纬度。

如需固定位置或跳过 IP 定位，可[手动设置经纬度](docs/weather-accuracy.md#fixed-location)。

Open-Meteo 数据采用 [CC BY 4.0](https://creativecommons.org/licenses/by/4.0/)。项目默认使用仅供非商业用途的免费 API，详见 [Open-Meteo 服务条款](https://open-meteo.com/en/terms)。

## 开发与贡献

参见[贡献指南](CONTRIBUTING.md)。项目源码采用 [GNU AGPL v3](LICENSE)。
