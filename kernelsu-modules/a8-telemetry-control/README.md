# Telemetry Control 0.1.0 — KernelSU

按 TelemetryCleaner 的 **18 个精确包名目录**编写的本地 KernelSU 模块。
提供查询、按用户停用、精确恢复和显式单包用户卸载。安装包和实现已在本机
构建、做模型测试；**没有在手机安装、运行、验证 Binder 接口或功能效果**。
这是独立实现，目录与归属见 `THIRD_PARTY_NOTICES.md`。

## 默认行为

- 安装只放置文件，不改变包状态。KernelSU 管理器 **Action** 按钮在
  “停用 HONOR 三包/user 0”与“恢复本模块对这三包的停用”之间切换。
  部分失败会报告错误；下次 Action 优先恢复已记录的停用，包括中断的恢复。
- 自动 service 默认关闭；`enable-boot` 才允许 KernelSU boot/late-load
  在 `sys.boot_completed=1` 后应用 **HONOR 三包/user 0**，从不自动卸载。
  临时 root 若没有触发 KernelSU 的 service 生命周期，需手动 `apply`。
  `restore`/Action 恢复不会关闭该独立选择；若要停止以后重新应用，再执行 `disable-boot`。
- 默认三包：`com.hihonor.android.UEInfoCheck`、
  `com.hihonor.android.AutoRegSms`、`com.hihonor.regservice`。
- 停用采用原始 PackageManager 状态 `DISABLED_USER=3`、
  `DONT_KILL_APP=1`。三包可能共享 `phone` UID 1001；只操作精确包名，
  不按 UID、不 force-stop、不杀进程。

**DONT_KILL_APP 是减少共享进程影响的边界：已运行的代码可能继续存活。**
回读状态为 3 只能证明包管理状态已停用，不能证明当前进程退出、网络停止、
上报彻底关闭或其他共享依赖完全不受影响。本模块不触碰手机管家整包/TMS、
安全设置、appops、通知、网络、随机 ID、Google、X、微信或其他旧模块。

## 手动命令

以下均是将来在设备已有 root、独立安装模块后执行的示例；本次未执行。
每个命令须有 UID 0。`status` 也使用官方 Binder getter，不读写 ABX/XML。

```sh
su -c 'sh /data/adb/modules/a8-telemetry-control/ctl.sh status'
su -c 'sh /data/adb/modules/a8-telemetry-control/ctl.sh apply'
su -c 'sh /data/adb/modules/a8-telemetry-control/ctl.sh restore'
# 其他厂商、其他用户都需要明确选择。先只读检查实际安装状态/serial/UID。
su -c 'sh /data/adb/modules/a8-telemetry-control/ctl.sh status --group XIAOMI --user 0'
su -c 'sh /data/adb/modules/a8-telemetry-control/ctl.sh apply --package com.miui.analytics --user 0'
su -c 'sh /data/adb/modules/a8-telemetry-control/ctl.sh restore --package com.miui.analytics --user 0'
su -c 'sh /data/adb/modules/a8-telemetry-control/ctl.sh enable-boot'
su -c 'sh /data/adb/modules/a8-telemetry-control/ctl.sh disable-boot'
```

组名：`HONOR`（默认）、`HUAWEI`、`COLOR_OS`、`XIAOMI`、`VIVO`、
`FLYME`、`NUBIA`、`CROSS_VENDOR`；`ALL` 仅手动明确选择时才遍历 18 项。
`--package` 与 `--group` 互斥。不存在、未安装、隐藏、身份未知、接口失败
均跳过/拒绝，命令返回非零并保留日志；不会把当前 user 的安装当作其他 user 已装。
默认 user 0；跨用户必须明确 `--user ID`，不会自动遍历平行空间/工作资料。

## 显式用户卸载（不会删除系统 APK）

模块提供与目录对应的用户卸载入口，但只允许已安装的 **系统 APK**、
**显式单包**、**显式 user**，而且必须加 `--allow-system-uninstall`。
这同时确认系统服务/共享 UID 的依赖风险。没有批量组卸载、自动卸载或删数据模式。
固定调用 `cmd package uninstall -k --user ID --versionCode VERSION PACKAGE`；
`-k` 始终保留数据，系统分区 APK 保留。不支持非系统 APK 卸载，因为
`install-existing` 不保证还有可安装的 APK 来源。

**卸载没有 DONT_KILL_APP 保证，可能终止目标及共享进程、影响注册/运营商服务。**
默认荣耀三包涉及 phone UID，操作前必须自行确认依赖。此入口不在 Action/service
路径。如下示例只展示语法，不代表建议卸载：

```sh
su -c 'sh /data/adb/modules/a8-telemetry-control/ctl.sh uninstall-user --package com.hihonor.android.UEInfoCheck --user 0 --allow-system-uninstall'
su -c 'sh /data/adb/modules/a8-telemetry-control/ctl.sh restore-install --package com.hihonor.android.UEInfoCheck --user 0'
```

`restore-install` 只对本模块记录的卸载执行 `install-existing`，核验实际
installed 标志，再恢复原始启用状态。**这不是数据备份：即使使用 -k，恢复安装
也不保证账号、权限、数据、运营商注册或其他运行效果完整恢复。** 不对原本未安装
的用户执行 install-existing，也不把输出 `Success` 当作成功；返回码和独立回读
必须同时满足。若系统卸载策略、CLI 版本约束或 Binder 查询不兼容，拒绝推进。

## 快照、失败与回滚

状态保存在模块外 `/data/adb/a8-telemetry-control/`，仅 root 可读写
（目录 0700、文件 0600）。每个 user/package 有一个永不覆盖的 `.original`：
user serial、installed、hidden、原始 enabled 0/1/2/3/4、身份摘要、UID、
SYSTEM 标志、versionCode。摘要绑定精确包名、版本、APK codePath、更新时间、
当前签名证书和 UID。原始 `DEFAULT=0` 与强制 `ENABLED=1` 严格区分；不使用
`ApplicationInfo.enabled` 推断原始状态。

每次修改前保存并同步原快照，再原子记录 `pending` 账本；返回码和回读确认后
记 `active`。写后失败仍保留 `pending`，后续可以尝试恢复。恢复阶段也有账本，
支持重复执行和部分失败重试；`mkdir` 锁防止本模块并发操作。原本 disabled
（2/3/4）的包不会因 `apply` 而归本模块所有，不会恢复成 enabled。

恢复只处理本模块记录的事务。user serial 改变、版本/签名/codePath/UID改变、
外部安装/隐藏/启用状态与预期不符时停止并保留证据，不盲目回写。
**检测存在边界：用户手动选择与模块预期相同的值无法辨认；Binder 的比较检查
与写入也不是系统级原子 CAS，外部工具在极短窗口竞争或断电可能需要人工核对。**
卸载命令带 observed versionCode 守卫；其他身份与 serial 在前后回读核验。
原始快照绑定旧版本；OTA/包更新后不会自动重建或覆盖旧快照。先人工核对旧账本
与新包身份，不能简单删除备份来绕过冲突。

如果锁因 SIGKILL/断电遗留，先确认没有 `ctl.sh` 或其 helper 在运行，再核对
`lock/pid`；只有确认无活动事务后才手动移除该 `lock` 目录。不要并发 apply。
日志在 `events.log`，包括失败/跳过/冲突，适当自行归档；不要公开真实设备日志。

禁用/移除 KernelSU 模块只是停止后续 hook；**已经持久化的包状态不会自动回滚**。
`uninstall.sh` 关闭自动 apply，保留外部快照，不改包。应先显式 `restore` /
`restore-install` 并确认，再卸模块；如果已移除，可重装相同模块利用原账本恢复。
升级只更换代码/DEX/目录，不覆盖原快照、启动选择或已有 module disable 标志。
模块备份不是系统/用户数据备份；不要发布或从不可信来源导入账本。

## 实现与兼容边界

`helper.dex` 通过本地 UID0 `app_process` 调用官方 IPackageManager/IUserManager：
精确 getter、user serial、签名身份、`setApplicationEnabledSetting(...,1,user,null)`。
使用真实 root 身份；`callingPackage=null` 在已审同版本 PMS application setter
显式转为实际 Binder UID 的字符串，并继续原有权限/厂商保护检查。无全局 PMS hook，
无伪装 shell/android 调用方；厂商若静默过滤设置，回读失败就停止。没有无 flag
的 `pm disable` 后备路径，没有运行时联网或下载。

本机源码依据：MagicOS 同版本 `services.jar` SHA256
`9194634baef88a2d5bdf54e3b0fef3d42d6b9fe0c68387b938713735777857e5`，
`IPackageManagerImpl.setApplicationEnabledSetting` 的 null 分支及共用 setter。
这只是静态接口依据，**不是本模块运行验证**。其他系统的隐藏接口、SELinux、
root 授权、KernelSU 版本或系统卸载策略可能不同；任何未知值都会拒绝修改。
SDK API35 编译、min API28 输出 DEX039；无需解析 Android 17 的 ABX 文件。
临时 root 不由模块提供，重启后是否有 root/是否触发生命周期取决于设备环境；
包启用状态通常持久保存在 PackageManager，而非依赖常驻进程。

与 TelemetryCleaner 的差异：没有 Android GUI、Shizuku、Dhizuku、运行时
自定义目标、运营商自动匹配或上游自动卸载流程；系统用户卸载为手动且强制保数据，
非系统包卸载不支持。18 项目录不等于已验证每一厂商的效果。

## 本机检查与构建

从仓库根运行：

```sh
python3 tests/telemetry-control/test_transactions.py
ANDROID_SDK_ROOT=/path/to/android-sdk scripts/telemetry-control/build.sh
scripts/telemetry-control/package.sh
```

build 需要 JDK、API35 `android.jar` 和 build-tools 35.0.0 的 d8，或显式
`ANDROID_JAR`/`D8`；打包只使用本机文件，输出独立 ZIP/SHA256。模型测试仅替换
临时目录内适配器，覆盖事务失败/冲突/恢复；不能证明设备 Binder/框架/运行效果。
安装 ZIP 可交给 KernelSU 管理器；也可使用仓库定向安装入口
`sh install.sh SOURCE a8-telemetry-control`，它只安装本模块且不执行 service/apply。
**不要用不带模块选择的旧批量安装命令重放其他模块。**
