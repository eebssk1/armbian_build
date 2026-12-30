# mybuild

本配置为 Orange Pi 5 Pro 镜像添加无人值守初始化。
入口为 [own build 工作流](../../.github/workflows/build.yml)。
仅支持新刷 current 镜像。不要从旧 edge 系统原地升级。

## 内核

使用 Armbian 原生 current，跟随 `linux-7.3.y` 的全部小版本。
若 current 离开 `rockchip64-7.3`，构建会停止。先迁移内核配置和补丁。
仅本板的 current 内核关闭 FORTIFY。Clang 另关闭上下文分析。
工作流默认使用 Clang 和 ThinLTO。可关闭 ThinLTO 或改用 GCC。
内核和 RKNN 模块共用[调优参数](kernel-flags.sh)。
工作流固定 pahole 1.32。打包前用宿主的 libbpf1 检查内核 BTF 数据段。
用 `MYBUILD_PAHOLE` 指定 pahole 1.32 或更新版本的绝对路径。发布构建必须指定此项。
构建 RKNN 时用 `PAHOLE` 指定同一路径。
本地复用时，按编译器选择 `MYBUILD_TUNE=clang` 或 `MYBUILD_TUNE=gcc`。
自定义 `KERNEL_EXTRA_CFLAGS` 时，不指定 `MYBUILD_TUNE`。

仅当目标编译器同时支持 `-Wstrict-prototypes` 和 `-Wdeprecated-non-prototype` 时，才将严格原型错误降为警告。
探测失败时保持原有严格检查。无原型带参调用、原型错参和类型冲突仍报错。
此规则仅适用于本板 current 内核 `drivers/` 下的内建和模块 C 对象。
原生和新增驱动的旧式定义、声明均适用。外部模块不变。

## 仓库机密

在 **Settings → Secrets and variables → Actions → Repository secrets** 添加以下六项。

| 机密名称 | 用途 |
| --- | --- |
| ROOT_PASSWORD | root 密码。 |
| USER_NAME | 普通用户名。以小写字母开头；允许数字、下划线和连字符；最多 32 字符；禁止 root。 |
| USER_PASSWORD | 普通用户密码。 |
| WIFI_SSID | Wi-Fi 热点名。最多 32 个 UTF-8 字节。 |
| WIFI_PASSWORD | WPA/WPA2 个人网络密码。支持 8–63 个可打印 ASCII 字符，或 64 位十六进制密钥。 |
| IMAGE_PASSWORD | 镜像解压密码。使用独立强密码。 |

任意一项机密未设置或为空时，工作流打印警告并整体切换为普通模式。
普通模式不注入账户或 Wi-Fi 凭据，也不加密镜像。
准备脚本会清除上次生成的私有输入，避免复用旧凭据。
六项机密齐全但内容非法时，工作流仍报错停止。
所有机密均禁止换行和空字符。

## 镜像默认值

- 私有模式：首次启动的控制台自动登录执行 Armbian 原生账户预设。
- 普通模式：保留 Armbian 默认账户和交互式首次登录流程，不预设 Wi-Fi。
- 普通用户权限和自动登录清理由 Armbian 原生流程管理。
- 私有模式在镜像封装时即替换默认 root 密码。
- 时区为上海。默认语言为简体中文，字符集为 UTF-8。
- 私有模式下，NetworkManager 自动连接 Wi-Fi，使用 DHCP 和 IPv6 自动配置。
- 临时目录使用 Armbian 的 zram 压缩 ext4，不使用普通 tmpfs。
- 保留 zram 服务和原有压缩日志。禁用 zram swap。
- 临时目录保留默认逻辑容量：物理内存的一半。

私有模式的账户预设和 Wi-Fi 配置包含明文凭据，仅允许 root 读取。
Armbian 在初始化成功后删除账户预设，保留 Wi-Fi 配置。
预设执行依赖 Armbian 的控制台自动登录，不增加自定义启动服务。
Wi-Fi 使用 NetworkManager 原生连接文件，因为现有自定义脚本移除了 Netplan。
解密镜像和构建磁盘均属于敏感数据。归档加密不加密安装后的文件系统。

## 发布产物

私有模式发布加密 7z 压缩包，启用 AES-256 和文件名加密。
普通模式发布未加密 xz 压缩包，不执行加密步骤。
同时发布归档 SHA-256 校验文件，以及已有 Debian 软件包。
工作流还会用本轮内核和 headers 构建可选的 RKNN 驱动包。两种模式均在同一 Release 单独发布该 deb。
下载构建标识相同的内核、DTB 和 RKNN 三个包；板上不需要 headers。见[安装说明](../../packages/rknpu-orangepi5pro/README.md#install-and-select-the-driver)。
归档通过完整性检查后，才删除原始镜像。
不发布原始镜像、镜像元数据或构建日志。

私有镜像使用 7-Zip 解压。在密码提示处输入 IMAGE_PASSWORD 对应的值。
普通镜像直接解压，无需密码。
每次只上传当前模式对应的镜像格式。
同一标签可能保留旧 edge 附件。只选本轮 current 镜像和配套包。

## 核对新镜像的配套包

工作流记录本轮 Trixie arm64 镜像实际使用的两个包：

- `armbian-bsp-cli-orangepi5pro-current`。
- 配套的 `base-files`。Armbian 的构建名为 `armbian-base-files`，Debian 包名仍是 `base-files`。

按对应 Actions 运行的 `Paired release assets` 记录核对两个完整文件名。
配套包版本包含 BSP 版本、Debian 上游版本和 `-trixie` 后缀。
不要用 Debian 同名 Essential 包替代。无法确认配对时，请停止。

## 本地构建

私有构建需将上述六项机密导出为环境变量。
普通构建无需设置机密。
使用 Python 3 运行[机密准备脚本](../../.github/scripts/prepare-mybuild.py)。
指定 `BOARD=orangepi5pro` 时，[mybuild](../config-mybuild.conf) 默认选择 current。
将参数传给构建命令，不要沿用 `BRANCH=edge`。以下为 GCC 示例：

```sh
./compile.sh mybuild BOARD=orangepi5pro BRANCH=current RELEASE=trixie \
  BUILD_DESKTOP=no BUILD_MINIMAL=yes EXPERT=yes KERNEL_CONFIGURE=no \
  NETWORKING_STACK=network-manager COMPRESS_OUTPUTIMAGE=sha,img ATF_COMPILE=yes MYBUILD_TUNE=gcc
```

Clang、LLD 和 ThinLTO 参数见[工作流](../../.github/workflows/build.yml)。
私有构建完成后，使用 Bash 运行[加密脚本](../../.github/scripts/encrypt-images.sh)。
普通构建使用 xz 压缩；完整命令见[工作流](../../.github/workflows/build.yml)。
构建结束后删除生成的私有目录；位置见[准备脚本](../../.github/scripts/prepare-mybuild.py)。
Git 忽略私有目录。
