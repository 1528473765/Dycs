# DYPublishInfo

独立的抖音发布时间信息插件

## 功能
- 仅视频播放页面显示，不处理个人主页作品封面
- 具体发布时间、作品几天前发布、发布地区、视频分辨率、视频帧率五个独立开关
- 显示顺序：具体发布时间 作品几天前发布 省份 城市 分辨率/帧率徽标（如 [1080P|30fps]，左浅右深的胶囊样式；只开一项时显示单段徽标）
- 相对时间超过 30 天后按每 30 天递增一个月


## 分辨率与帧率
`DYVideoInfo.m` 只读当前作品模型，`DYVideoBadge.m` 把结果渲染成徽标图片内嵌在发布时间行末尾：分辨率取宽高短边并吸附到最近档位（360P/720P/1080P/2K/4K，864 单独显示 `864P`），优先取 `video.width/height`，缺失时用码率列表中面积最大的变体；帧率依次尝试视频模型、`videoExtraDic`/`metaInDicForm` 字典（`fps`/`video_fps`/`frame_rate` 等键）与码率列表，支持 `30000/1001` 这类分数写法。图文作品不显示这两项，取不到值时自动省略，不发网络请求。

## 地区解析
`DKPublishRegion.m` / `DKPublishRegionTable.m` 为 DYY 发布地区解析实现及原表移植。国内六位区划代码按县级、地级、省级顺序解析；海外国家/地区使用系统中文名称，原生 IP 属地作为兜底。GeoNames 查询需用户名，本插件当前传 nil，因此不会主动查询海外 geonameId。

## 编译
需要 Theos、iOS SDK、Logos。GitHub Actions 工作流目标产物为 dylib 与 rootless deb。

