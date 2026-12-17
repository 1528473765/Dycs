# DYPublishInfo

独立的抖音发布时间信息插件

## 功能
- 仅视频播放页面显示，不处理个人主页作品封面
- 具体发布时间、作品几天前发布、发布地区三个独立开关
- 显示顺序：具体发布时间 作品几天前发布 省份 城市
- 相对时间超过 30 天后按每 30 天递增一个月


## 地区解析
`DKPublishRegion.m` / `DKPublishRegionTable.m` 为 DYY 发布地区解析实现及原表移植。国内六位区划代码按县级、地级、省级顺序解析；海外国家/地区使用系统中文名称，原生 IP 属地作为兜底。GeoNames 查询需用户名，本插件当前传 nil，因此不会主动查询海外 geonameId。

## 编译
需要 Theos、iOS SDK、Logos。GitHub Actions 工作流目标产物为 dylib 与 rootless deb。

