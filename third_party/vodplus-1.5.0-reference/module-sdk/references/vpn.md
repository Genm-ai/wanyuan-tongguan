# VPN 模块开发

宿主手机版已注册受 `android.permission.BIND_VPN_SERVICE` 保护的 `VpnService`，并声明 VPN 前台服务类型。模块不注册 Android Service、不安装伴生 APK；实现协议和数据转发即可。系统授权只在用户主动点击连接时申请，安装或启用模块不会自动连接。

在清单的 `kind` 中加入 `vpn`，例如 `"kind": "ui,vpn"`。模块入口为每次连接创建一个会话。

```java
@Override
public VpnSession createVpn() {
    return new TunnelSession(environment);
}
```

`TunnelSession` 是模块自己的实现，不依赖宿主内部类。一个模块可以同时提供设置面板、底栏 Tab 和 VPN。

## 页面连接入口

在用户点击连接后调用；界面操作在主线程执行。

```java
Bundle options = new Bundle();
options.putString("profile", selectedProfileId);
host.vpn().start(options, accepted -> {
    if (accepted) host.message("正在连接");
});

// 以下操作只针对当前模块。
host.vpn().stop();
boolean running = host.vpn().isRunning();
```

`start` 每次检查 Android VPN 授权。需要授权时弹出系统确认页，取消则回调 false；已有授权时直接提交连接请求。true 表示服务启动请求已被接受，不表示远端握手成功。异步失败记录到模块日志并停止前台服务；模块自己的连接状态可由页面监听模块数据层展示。

`options` 只使用 Bundle 的标准类型，建议传配置 ID。账号、密钥从模块私有存储读取，不放进日志或通知。再次连接会关闭当前宿主 VPN 会话后创建新会话；同一宿主同时只有一个 VPN 会话。系统切换到其他 VPN 时会撤销本应用连接。

## 会话与系统接口

`VpnSession.start(vpn, options)` 在专用后台线程执行。完成初始化后返回，持续转发使用模块自己的线程或原生引擎；耗时初始化必须响应中断，不能无限阻塞。`close()` 在同一后台线程串行执行，关闭全部套接字、转发任务和原生句柄。

典型初始化顺序：

1. 读取所选配置，建立远端套接字。
2. 连接套接字前调用 `vpn.protect(socket)`，避免外层连接被自身隧道再次捕获；返回 false 时终止连接。
3. 通过协议握手得到地址、路由和 DNS，使用 `vpn.builder()` 设置；可使用 Android Builder 的按应用路由、MTU、IPv6 等能力。
4. 调用 `vpn.establish(builder)` 取得 `ParcelFileDescriptor`，交给自己的协议实现读写 IP 包。
5. 调用 `vpn.status("已连接")` 更新前台通知。连接错误或用户要求断开时调用 `vpn.stop()`。

```java
VpnService.Builder builder = vpn.builder()
        .setMtu(profile.mtu)
        .addAddress(profile.address, profile.prefixLength)
        .addRoute("0.0.0.0", 0)
        .addDnsServer(profile.dns);
ParcelFileDescriptor tun = vpn.establish(builder);
// 将 tun 交给模块自身的数据转发实现；不得直接忽略读取到的数据。
```

以上 `profile` 由模块协议提供。宿主没有内置远端服务器、VPN 协议或流量转发算法。

| 接口 | 作用 |
| --- | --- |
| `builder()` | 取得当前服务的 Android VPN Builder |
| `establish(builder)` | 建立并登记 TUN；系统授权失效时抛出异常 |
| `protect(int / Socket / DatagramSocket)` | 将外层连接排除在 VPN 路由之外 |
| `setUnderlyingNetworks(Network[])` | 指定承载网络，可传 null 交由系统选择 |
| `status(text)` | 更新当前连接的前台通知文本 |
| `stop()` | 请求结束当前会话 |

通过 `vpn.establish()` 建立的 TUN 由宿主兜底关闭，不要绕过它直接调用 Builder.establish，也不要 detachFd 后丢失描述符所有权。停止时宿主先关闭 TUN 并中断初始化，再调用模块 close。网络套接字和模块线程仍由模块释放；清理应幂等。

## 生命周期

- 关闭模块页面或切换 Tab 不会停止 VPN。
- 用户点击通知的“断开”、调用 stop、停用或卸载模块，都会结束当前连接。
- 系统撤销授权时释放 TUN 和模块会话。
- 当前不启用系统始终开启 VPN，也不在进程重启后自动连接；模块必须由用户从页面发起连接。
- Android 14 以上使用系统提供的 `systemExempted` 前台类型，前提是已获得 VPN 授权。通知权限与系统通知设置遵守 Android 行为。

开发验证应覆盖首次授权、取消授权、重复连接、页面关闭后继续运行、通知断开、系统撤销、初始化中停止及失败后的资源释放。测试时使用受控线路，避免替换设备上正在使用的其他 VPN。

系统契约参考：[Android VPN 指南](https://developer.android.com/develop/connectivity/vpn)、[前台服务类型](https://developer.android.com/develop/background-work/services/fgs/service-types#system-exempted)。
