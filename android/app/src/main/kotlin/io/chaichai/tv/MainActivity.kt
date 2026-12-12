package io.chaichai.tv

import android.content.Intent
import android.net.ConnectivityManager
import android.net.Uri
import android.net.wifi.WifiManager
import android.provider.Settings
import android.net.TrafficStats
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.Process
import android.os.SystemClock
import android.system.Os
import android.view.ViewTreeObserver
import android.view.inputmethod.InputMethodManager
import android.widget.EditText
import androidx.core.content.FileProvider
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.io.File
import java.net.InetSocketAddress
import java.net.ServerSocket
import java.security.MessageDigest
import java.util.UUID
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit
import org.yaml.snakeyaml.DumperOptions
import org.yaml.snakeyaml.LoaderOptions
import org.yaml.snakeyaml.Yaml
import org.yaml.snakeyaml.constructor.SafeConstructor
import org.yaml.snakeyaml.representer.Representer

/**
 * Native bridges:
 *  - io.chaichai.tv/system: per-app RX bytes (network speed), ABI, APK install.
 *  - io.chaichai.tv/mihomo: app-scoped mihomo core lifecycle.
 *
 * mihomo is packaged by CI as lib/<abi>/libmihomo.so (Android 10+ W^X forbids exec
 * from writable app storage) and its SHA-256 is pinned and checked before every run.
 * Any user YAML is parsed with SafeConstructor and its inbound surface is replaced:
 * one loopback-only, password-protected mixed port; no other ports/listeners; no TUN,
 * eBPF, iptables, DNS listener or allow-lan; private Unix control socket.
 * This makes the proxy usable only by this app's own HTTP clients. No VpnService and
 * no system proxy are ever touched.
 */
class MainActivity : FlutterActivity() {
    // The EditText is mounted only after Flutter receives a full OK press.
    private val imeFocus = ViewTreeObserver.OnGlobalFocusChangeListener { _, view ->
        if (view is EditText) view.post {
            if (view.hasFocus()) getSystemService(InputMethodManager::class.java)?.showSoftInput(view, InputMethodManager.SHOW_IMPLICIT)
        }
    }

    override fun onCreate(savedInstanceState: android.os.Bundle?) {
        super.onCreate(savedInstanceState)
        window.decorView.viewTreeObserver.addOnGlobalFocusChangeListener(imeFocus)
    }

    private val worker = Executors.newSingleThreadExecutor()
    private var multicastLock: WifiManager.MulticastLock? = null
    private val main = Handler(Looper.getMainLooper())
    @Volatile private var core: java.lang.Process? = null

    private val pinnedCoreSha256 = mapOf(
        "arm64" to "1369bebba2b7a6fe971fe6ece0cb5aa18c81e49c89dd8340f43e5e7583d3da36",
        "arm" to "5047466f174206ef718a505f09652ca8f17c1f126c4a60639dc1208be990c58d",
    )

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        val messenger = flutterEngine.dartExecutor.binaryMessenger
        MethodChannel(messenger, "io.chaichai.tv/system").setMethodCallHandler { call, result ->
            when (call.method) {
                "setDlnaMulticast" -> try {
                    if (call.arguments == true && multicastLock == null) {
                        val wifi = applicationContext.getSystemService(WifiManager::class.java)
                        multicastLock = wifi?.createMulticastLock("chaichai-dlna")?.apply { setReferenceCounted(false); acquire() }
                    } else if (call.arguments != true) releaseMulticast()
                    result.success(true)
                } catch (_: Exception) { result.success(false) }
                "rxBytes" -> result.success(TrafficStats.getUidRxBytes(Process.myUid()))
                "abi" -> result.success(Build.SUPPORTED_ABIS.firstOrNull() ?: "arm64-v8a")
                "caBundle" -> worker.execute {
                    try {
                        val path = exportCaBundle()
                        Handler(Looper.getMainLooper()).post { result.success(path) }
                    } catch (e: Exception) {
                        Handler(Looper.getMainLooper()).post { result.error("ca", e.message, null) }
                    }
                }
                "installApk" -> try {
                    result.success(installApk(call.argument<String>("path") ?: error("path required")))
                } catch (e: Exception) {
                    result.error("install", e.message, null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(messenger, "io.chaichai.tv/mihomo").setMethodCallHandler { call, result ->
            when (call.method) {
                "start" -> worker.execute { respond(result) { start(call) } }
                "stop" -> worker.execute { respond(result) { stopCore(); mapOf("running" to false) } }
                "validate" -> worker.execute { respond(result) { validate(call) } }
                else -> result.notImplemented()
            }
        }
    }

    /** DNS servers of the active network. Android has no /etc/resolv.conf, so mihomo cannot
     *  use the system resolver; without these it fails to resolve subscription and node hosts. */
    private fun systemDns(): List<String> = try {
        val cm = getSystemService(ConnectivityManager::class.java)
        val lp = cm?.getLinkProperties(cm.activeNetwork)
        lp?.dnsServers?.mapNotNull { it.hostAddress }?.filter { !it.contains('%') && !it.startsWith("fe80") } ?: emptyList()
    } catch (_: Exception) {
        emptyList()
    }

    /** Set while the user is on the "install unknown apps" screen; resumed in onResume. */
    private var pendingInstall: File? = null

    /** Returns "installer" when the system installer was opened, "permission" when the user
     *  must first allow this app to install packages (Android 8+). */
    private fun installApk(path: String): String {
        val f = File(path)
        require(f.isFile && f.canonicalFile == File(cacheDir, "updates/update.apk").canonicalFile) { "安装包不存在" }
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) {
            pendingInstall = f
            try {
                startActivity(Intent(Settings.ACTION_MANAGE_UNKNOWN_APP_SOURCES, Uri.parse("package:$packageName")))
            } catch (_: Exception) {
                // Some TV ROMs lack the per-app screen; fall back to the global security page.
                startActivity(Intent(Settings.ACTION_SECURITY_SETTINGS))
            }
            return "permission"
        }
        openInstaller(f)
        return "installer"
    }

    private fun openInstaller(f: File) {
        val uri = FileProvider.getUriForFile(this, "$packageName.update", f)
        val i = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, "application/vnd.android.package-archive")
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        startActivity(i)
    }

    override fun onResume() {
        super.onResume()
        val f = pendingInstall ?: return
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.O && !packageManager.canRequestPackageInstalls()) return
        pendingInstall = null
        if (f.isFile) try { openInstaller(f) } catch (_: Exception) {}
    }

    private fun respond(result: MethodChannel.Result, block: () -> Map<String, Any?>) {
        try {
            val v = block()
            main.post { result.success(v) }
        } catch (e: Exception) {
            main.post { result.error("mihomo", e.message, null) }
        }
    }

    private fun root(): File = File(filesDir, "mihomo").apply { mkdirs() }
    private fun abi(): String = File(applicationInfo.nativeLibraryDir).name
    private fun binary(): File = File(applicationInfo.nativeLibraryDir, "libmihomo.so")

    private fun sha256(file: File): String {
        val md = MessageDigest.getInstance("SHA-256")
        file.inputStream().use { s ->
            val buf = ByteArray(64 * 1024)
            while (true) {
                val n = s.read(buf)
                if (n < 0) break
                md.update(buf, 0, n)
            }
        }
        return md.digest().joinToString("") { "%02x".format(it) }
    }

    private fun verifiedCore(): File {
        val c = binary()
        require(c.isFile) { "此 APK 未内置 mihomo 核心（ABI: ${abi()}）" }
        val expected = pinnedCoreSha256[abi()] ?: error("不支持的 ABI：${abi()}")
        require(sha256(c) == expected) { "mihomo 核心 SHA-256 不匹配，拒绝执行" }
        return c
    }

    private data class RunResult(val exit: Int, val output: String)

    private fun run(exe: File, args: List<String>, timeoutMs: Long = 30_000): RunResult {
        val p = ProcessBuilder(listOf(exe.absolutePath) + args).directory(root()).redirectErrorStream(true).start()
        val reader = Executors.newSingleThreadExecutor()
        val out = reader.submit<String> {
            p.inputStream.bufferedReader().use { s ->
                val sb = StringBuilder()
                val buf = CharArray(4096)
                while (true) {
                    val n = s.read(buf)
                    if (n == -1) break
                    val keep = minOf(n, 8000 - sb.length)
                    if (keep > 0) sb.append(buf, 0, keep)
                }
                sb.toString()
            }
        }
        try {
            val deadline = SystemClock.elapsedRealtime() + timeoutMs
            while (true) {
                val exit = try { p.exitValue() } catch (_: IllegalThreadStateException) { null }
                if (exit != null) return RunResult(exit, out.get(5, TimeUnit.SECONDS))
                if (SystemClock.elapsedRealtime() >= deadline) return RunResult(-1, "mihomo 执行超时")
                Thread.sleep(50)
            }
        } finally {
            if (Build.VERSION.SDK_INT >= 26) p.destroyForcibly() else p.destroy()
            reader.shutdownNow()
        }
    }

    private fun freePort(): Int = ServerSocket().use { it.bind(InetSocketAddress("127.0.0.1", 0)); it.localPort }

    /** Parses user YAML safely and rewrites every inbound field to the app-only boundary. */
    @Suppress("UNCHECKED_CAST")
    private fun enforce(yaml: String, mixedPort: Int, controller: File, secret: String, user: String, pass: String): String {
        require(yaml.length <= 1024 * 1024) { "配置超过 1 MiB" }
        val opts = LoaderOptions().apply {
            isAllowDuplicateKeys = false
            maxAliasesForCollections = 64
            nestingDepthLimit = 50
            codePointLimit = 1024 * 1024
        }
        val dump = DumperOptions().apply { defaultFlowStyle = DumperOptions.FlowStyle.BLOCK; isAllowUnicode = true; width = 4096 }
        val doc = try { Yaml(SafeConstructor(opts), Representer(dump), dump, opts).load<Any?>(yaml) } catch (_: Exception) { error("YAML 格式不正确、含重复键或超出解析限制") }
        require(doc is Map<*, *> && doc.keys.all { it is String }) { "配置根节点必须为 YAML 映射" }
        // Keep outbound policy only. Newly introduced core inbounds must stay opt-in here.
        val outbound = setOf("mode", "ipv6", "log-level", "geo-auto-update", "geodata-mode",
            "geox-url", "proxies", "proxy-groups", "proxy-providers", "rule-providers", "rules",
            "sub-rules", "hosts", "profile", "sniffer", "unified-delay", "tcp-concurrent",
            "global-client-fingerprint", "keep-alive-interval", "keep-alive-idle")
        val m = LinkedHashMap((doc as Map<String, Any?>).filterKeys { it in outbound })
        m["mixed-port"] = mixedPort
        m["bind-address"] = "127.0.0.1"
        m["allow-lan"] = false
        m["listeners"] = emptyList<Any>()
        m["authentication"] = listOf("$user:$pass")
        m["skip-auth-prefixes"] = emptyList<Any>()
        m["lan-allowed-ips"] = listOf("127.0.0.1/32")
        m["external-controller-unix"] = controller.absolutePath
        m["secret"] = secret
        m["tun"] = mapOf("enable" to false)
        // DNS: never a listener; always enabled with explicit IP nameservers, because the core
        // runs without /etc/resolv.conf on Android (system resolver unusable).
        val ips = (systemDns() + listOf("223.5.5.5", "119.29.29.29", "1.1.1.1")).distinct()
        m["dns"] = mapOf("enable" to true, "ipv6" to false, "default-nameserver" to ips,
            "nameserver" to ips, "proxy-server-nameserver" to ips)
        return Yaml(dump).dump(m)
    }

    private fun validate(call: MethodCall): Map<String, Any?> {
        val yaml = call.argument<String>("yaml") ?: error("yaml required")
        val c = verifiedCore()
        val f = File(root(), "candidate.yaml")
        val r = try {
            f.writeText(enforce(yaml, freePort(), File(root(), "validate.sock"), UUID.randomUUID().toString(), UUID.randomUUID().toString(), UUID.randomUUID().toString()))
            run(c, listOf("-d", root().absolutePath, "-t", "-f", f.absolutePath), 60_000)
        } finally { f.delete() }
        return mapOf("ok" to (r.exit == 0), "output" to if (r.exit == 0) "校验通过" else "配置无效")
    }

    @Synchronized
    private fun stopCore() {
        core?.let { if (Build.VERSION.SDK_INT >= 26) it.destroyForcibly() else it.destroy() }
        core = null
        File(root(), "config.yaml").delete()
        File(root(), "core.log").delete()
    }

    @Synchronized
    private fun start(call: MethodCall): Map<String, Any?> {
        val yaml = call.argument<String>("yaml") ?: error("yaml required")
        val secret = call.argument<String>("secret") ?: error("secret required")
        val user = call.argument<String>("proxyUser") ?: error("proxyUser required")
        val pass = call.argument<String>("proxyPass") ?: error("proxyPass required")
        val c = verifiedCore()
        stopCore()
        val version = run(c, listOf("-v"), 10_000).output.trim().lineSequence().firstOrNull()
        val mixed = freePort()
        val ctl = File(root(), "controller.sock").also { it.delete() }
        val cfg = File(root(), "config.yaml")
        val tmp = File(root(), "config.tmp")
        try {
            tmp.writeText(enforce(yaml, mixed, ctl, secret, user, pass))
            val check = run(c, listOf("-d", root().absolutePath, "-t", "-f", tmp.absolutePath), 60_000)
            if (check.exit != 0) return mapOf("running" to false, "output" to "配置无效", "version" to version)
            Os.rename(tmp.absolutePath, cfg.absolutePath)
        } finally { tmp.delete() }
        File(root(), "core.log").delete()
        val builder = ProcessBuilder(listOf(c.absolutePath, "-d", root().absolutePath, "-f", cfg.absolutePath))
            .directory(root()).redirectErrorStream(true)
        if (Build.VERSION.SDK_INT >= 26) builder.redirectOutput(File("/dev/null"))
        val p = try { builder.start() } catch (e: Exception) { cfg.delete(); throw e }
        if (Build.VERSION.SDK_INT < 26) {
            kotlin.concurrent.thread(isDaemon = true, name = "mihomo-output") {
                try { p.inputStream.use { input -> val buf = ByteArray(4096); while (input.read(buf) != -1) {} } } catch (_: java.io.IOException) {}
            }
        }
        core = p
        Thread.sleep(400)
        val alive = try { p.exitValue(); false } catch (_: IllegalThreadStateException) { true }
        if (!alive) {
            stopCore()
            return mapOf("running" to false, "output" to "核心提前退出", "version" to version)
        }
        return mapOf("running" to true, "mixedPort" to mixed, "controllerPath" to ctl.absolutePath, "version" to version, "abi" to abi())
    }

    /**
     * mpv's TLS (ffmpeg + mbedTLS/OpenSSL) cannot read Android's certificate store, so with
     * verification on it trusts nothing and every https stream fails. Export the CAs the
     * system trusts (system + user-installed, i.e. what Dart/OkHttp already use) as PEM for
     * mpv's tls-ca-file. Regenerated when the set changes.
     */
    private fun exportCaBundle(): String {
        val ks = java.security.KeyStore.getInstance("AndroidCAStore").apply { load(null) }
        val sb = StringBuilder()
        var n = 0
        for (alias in ks.aliases()) {
            val cert = ks.getCertificate(alias) as? java.security.cert.X509Certificate ?: continue
            try { cert.checkValidity() } catch (_: Exception) { continue }
            // FFmpeg rejects the whole file if mbedTLS cannot parse a single entry, so keep
            // only key/signature types mbedTLS 3.x handles (RSA, NIST EC; SHA-1/2 family).
            val key = cert.publicKey
            val keyOk = when (key) {
                is java.security.interfaces.RSAPublicKey -> key.modulus.bitLength() in 1024..8192
                is java.security.interfaces.ECPublicKey -> key.params.curve.field.fieldSize in setOf(256, 384, 521)
                else -> false
            }
            val sig = cert.sigAlgName.uppercase()
            val sigOk = Regex("^SHA(1|224|256|384|512)WITH(RSA|ECDSA)$").matches(sig)
            if (!keyOk || !sigOk) continue
            sb.append("-----BEGIN CERTIFICATE-----\n").append(android.util.Base64.encodeToString(cert.encoded, android.util.Base64.DEFAULT)).append("-----END CERTIFICATE-----\n")
            n++
        }
        if (n == 0) error("系统证书库为空")
        val out = File(filesDir, "tls/ca-bundle.pem")
        out.parentFile?.mkdirs()
        val bytes = sb.toString().toByteArray()
        if (!out.isFile || !out.readBytes().contentEquals(bytes)) {
            val tmp = File(out.parentFile, "ca-bundle.tmp")
            tmp.writeBytes(bytes)
            Os.rename(tmp.absolutePath, out.absolutePath)
        }
        return out.absolutePath
    }

    private fun releaseMulticast() {
        multicastLock?.let { if (it.isHeld) it.release() }
        multicastLock = null
    }

    override fun onDestroy() {
        window.decorView.viewTreeObserver.removeOnGlobalFocusChangeListener(imeFocus)
        releaseMulticast()
        worker.execute { stopCore() }
        worker.shutdown()
        super.onDestroy()
    }
}
