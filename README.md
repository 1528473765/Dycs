# DYPublishInfo

独立的抖音发布时间信息插件

## 功能
- 仅视频播放页面显示，不处理个人主页作品封面
- 具体发布时间、作品几天前发布、发布地区三个独立开关
- 显示顺序：具体发布时间 作品几天前发布 省份 城市
- 相对时间超过 30 天后按每 30 天递增一个月
- 直播悬浮液态胶囊：实时在线人数、已开播时长，各支持 关 / 标准液态 / 清透液态 三档

## 直播悬浮液态胶囊
- `DYLiveLiquidPillView`：液态胶囊视图，标准档为系统毛玻璃 + 深色磨砂底 + 浅色细描边 + 柔和投影；人数胶囊绿点、时长胶囊红点；清透档为透明背景、仅保留文字阴影。
- `DYLiveOverlayManager`：在直播预览/直播间页面出现时挂载胶囊、离开时移除；1s 定时器兜底刷新，并在 `viewDidLayoutSubviews` 后重新吸附到进入直播间按钮正上方。只有识别出真实房间模型（带 `userCount / totalUser / stats / roomID` 等标记）才显示胶囊，普通视频页不会误挂。胶囊默认可拖拽。
- 吸附锚点：递归遍历宿主 VC 视图层级，匹配原 dylib 引用的预流引导视图 `AWELivePrestreamGuideView`（其文字标签为 `AWELiveFeedStatusLabel`，即“点击进入直播间”CTA），多连麦/分发页兜底匹配 `AWELivePreStreamLiveCommonGuideView`；取其在宿主视图中的坐标，胶囊组水平居中于按钮、堆叠在按钮上方（红点时长在上、绿点人数在下）。未找到锚点时回退到底部居中默认位置。
- 已按 AwemeCore 41.4.0 静态核对的链路：预览页 `AWELiveNewPreStreamViewController` → `viewModel`（`AWELiveNewPreStreamViewModel`）→ `room`（`HTSLiveRoom`）；兜底再走 VC 的 `model`（`AWEAwemeModel` → `AWELiveRoom.userCount`）以及 `roomService / previewRoomService / enterRoomManager / containerPlugin`。人数读 `userCount` / 嵌套 `stats.totalUser`（优先 App 自带 `totalUserStr / popularityStr` 等展示串），开播时间读 `startTime` / `createTime`（毫秒时间戳自动换算）。其余旧版选择器作为兜底保留。

### 偏好键（域 `com.dy.publishinfo`）
| 键 | 含义 | 取值 |
| --- | --- | --- |
| `DYPI_LiveViewerMode` | 直播外液态显示实时人数 | 0 关 / 1 标准 / 2 清透 |
| `DYPI_LiveDurationMode` | 直播外液态显示已开播时长 | 0 关 / 1 标准 / 2 清透 |

### 数据来源与签名 / IM 说明
- 本插件**不在 tweak 内复刻签名**（X-Gorgon / X-Khronos / X-Argus / X-Ladon / a_bogus 等），也不自己发 `webcast/room/info`、`webcast/room/stats` 请求；人数与开播时间直接读取 App 内存中已由 App 内部服务（带签名的网络请求）与直播 IM 更新好的房间模型。
- 与原商业 dylib 一致：原 dylib 二进制内同样不含签名算法串，也是复用 App 内部已带签名/设备指纹的服务与 IM 回调。本移植通过 VM 入口 hook + 1s 兜底轮询读取同一模型；若需要做到 IM 消息到达的逐帧级实时推送，需在真机上进一步挂接内部 `HTSLiveMessageDispatcher` 的消息注册回调（当前静态解析未定位到其公开注册方法，列为后续适配点）。
- 抖音不同版本的直播控制器 / 房间模型类名与属性名可能变化。若某一档开播后胶囊不显示，在 `DYLiveOverlayManager.m` 的房间模型、人数、时间三组选择器数组里补上当前版本对应的选择器即可。

## 地区解析
`DKPublishRegion.m` / `DKPublishRegionTable.m` 为 DYY 发布地区解析实现及原表移植。国内六位区划代码按县级、地级、省级顺序解析；海外国家/地区使用系统中文名称，原生 IP 属地作为兜底。GeoNames 查询需用户名，本插件当前传 nil，因此不会主动查询海外 geonameId。

## 编译
需要 Theos、iOS SDK、Logos。GitHub Actions 工作流目标产物为 dylib 与 rootless deb。

