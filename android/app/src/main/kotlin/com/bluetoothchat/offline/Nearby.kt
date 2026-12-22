package com.bluetoothchat.offline

import android.Manifest
import android.annotation.SuppressLint
import android.app.Activity
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothManager
import android.bluetooth.BluetoothServerSocket
import android.bluetooth.BluetoothSocket
import android.bluetooth.le.BluetoothLeScanner
import android.bluetooth.le.ScanCallback
import android.bluetooth.le.ScanFilter
import android.bluetooth.le.ScanResult
import android.bluetooth.le.ScanSettings
import android.content.Intent
import android.content.pm.PackageManager
import android.location.LocationManager
import android.os.Build
import android.os.Handler
import android.os.Looper
import android.os.ParcelUuid
import android.provider.Settings
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import java.util.UUID
import java.util.concurrent.Executors
import dev.zeekr.bluetooth_low_energy_android.RangeSupport

// Permission checks run before each session. Android may also revoke access mid-session.
@SuppressLint("MissingPermission")
class Nearby(private val activity: Activity, messenger: BinaryMessenger) {
    private val channel = MethodChannel(messenger, "nearchat/nearby")
    private val main = Handler(Looper.getMainLooper())
    private val manager = activity.getSystemService(BluetoothManager::class.java)
    private val adapter get() = checkNotNull(manager.adapter)
    private var request: Pair<String, MethodChannel.Result>? = null
    private var scanner: BluetoothLeScanner? = null
    private var callback: ScanCallback? = null
    private val classicId = UUID.fromString("e361cc65-71f5-4210-beb9-8b56dea6eb20")
    private val reads = Executors.newSingleThreadExecutor()
    private val writes = Executors.newSingleThreadExecutor()
    private var server: BluetoothServerSocket? = null
    private var socket: BluetoothSocket? = null
    private var generation = 0
    private var disposed = false
    private var scanMode = "Stopped"
    private var scanPowerTask: Runnable? = null

    init { channel.setMethodCallHandler(::handle) }

    private fun handle(call: MethodCall, result: MethodChannel.Result) {
        try {
            when (call.method) {
                "prepare" -> prepare(call.arguments as String, result)
                "check" -> prepare(call.arguments as String, result, false)
                "scan" -> {
                    scan(ParcelUuid.fromString(call.arguments as String))
                    result.success(null)
                }
                "scanFiltered" -> {
                    scan(ParcelUuid.fromString(call.arguments as String), true)
                    result.success(null)
                }
                "stop" -> { stop(); result.success(null) }
                "stopScan" -> { stopScan(); result.success(null) }
                "discoveryHint" -> {
                    val hint = call.arguments as? String
                    require(hint == null || Regex("^[0-9a-f]{16}$").matches(hint))
                    RangeSupport.discoveryHint = hint?.chunked(2)?.map { it.toInt(16).toByte() }?.toByteArray()
                    result.success(null)
                }
                "keepAlive" -> {
                    if (!RelayService.running) {
                        val intent = Intent(activity, RelayService::class.java)
                        if (Build.VERSION.SDK_INT >= 26) activity.startForegroundService(intent)
                        else activity.startService(intent)
                    }
                    result.success(null)
                }
                "stopBackground" -> {
                    activity.stopService(Intent(activity, RelayService::class.java))
                    result.success(null)
                }
                "rangeStatus" -> result.success(RangeSupport.snapshot() + mapOf(
                    "codedSupported" to (Build.VERSION.SDK_INT >= 26 && adapter.isLeCodedPhySupported),
                    "extendedSupported" to (Build.VERSION.SDK_INT >= 26 && adapter.isLeExtendedAdvertisingSupported),
                    "scanning" to scanMode,
                    "background" to RelayService.running
                ))
                "settings" -> {
                    activity.startActivity(Intent(Settings.ACTION_BLUETOOTH_SETTINGS))
                    result.success(null)
                }
                "list" -> result.success(adapter.bondedDevices.filter {
                    it.type != BluetoothDevice.DEVICE_TYPE_LE
                }.associate { it.address to (it.name ?: "Paired device") })
                "listen" -> listen(result)
                "connect" -> connect(call.arguments as String, result)
                "write" -> write(call.arguments as ByteArray, result)
                else -> result.notImplemented()
            }
        } catch (_: SecurityException) {
            result.error("permission", "Allow Nearby devices in Bluetooth Chat app permissions.", null)
        } catch (_: Exception) {
            result.error("bluetooth", "Bluetooth could not start. Check Bluetooth and try again.", null)
        }
    }

    private fun permissions(mode: String): Array<String> {
        return if (Build.VERSION.SDK_INT >= 31) {
            when (mode) {
                "mesh" -> arrayOf(Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_ADVERTISE, Manifest.permission.BLUETOOTH_SCAN)
                "host" -> arrayOf(Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_ADVERTISE)
                "scan" -> arrayOf(Manifest.permission.BLUETOOTH_CONNECT, Manifest.permission.BLUETOOTH_SCAN)
                else -> arrayOf(Manifest.permission.BLUETOOTH_CONNECT)
            }
        } else if (mode == "paired") {
            emptyArray()
        } else {
            arrayOf(Manifest.permission.ACCESS_COARSE_LOCATION, Manifest.permission.ACCESS_FINE_LOCATION)
        }
    }

    private fun prepare(mode: String, result: MethodChannel.Result, ask: Boolean = true) {
        val required = permissions(mode)
        if (required.any { activity.checkSelfPermission(it) != PackageManager.PERMISSION_GRANTED }) {
            if (ask && request == null) {
                request = mode to result
                activity.requestPermissions(required, 7318)
            } else {
                val permission = if (Build.VERSION.SDK_INT >= 31) "Nearby devices" else "Location"
                result.error("permission", "Allow $permission in Bluetooth Chat app permissions, then try again.", null)
            }
            return
        }
        if (manager.adapter?.isEnabled != true) {
            result.error("off", "Turn on Bluetooth, then try again.", null)
            return
        }
        if ((mode == "scan" || mode == "mesh") && Build.VERSION.SDK_INT < 31) {
            val lm = activity.getSystemService(LocationManager::class.java)
            val enabled = if (Build.VERSION.SDK_INT >= 28) lm.isLocationEnabled else
                lm.isProviderEnabled(LocationManager.GPS_PROVIDER) ||
                    lm.isProviderEnabled(LocationManager.NETWORK_PROVIDER)
            if (!enabled) {
                result.error("location", "Turn on Location on this phone to scan, or use Paired phones.", null)
                return
            }
        }
        result.success(null)
    }

    fun permissionResult(code: Int) {
        if (code != 7318) return
        val (mode, result) = request ?: return
        request = null
        try { prepare(mode, result, false) }
        catch (_: Exception) { result.error("permission", "Check Bluetooth permissions and try again.", null) }
    }

    // Match in software. Some controllers drop 128-bit UUID filters before the app sees them.
    private fun scan(service: ParcelUuid, filtered: Boolean = false, extended: Boolean = true, balanced: Boolean = false) {
        stopScan()
        val ble = checkNotNull(adapter.bluetoothLeScanner)
        val reported = mutableMapOf<String, Long>()
        val listener = object : ScanCallback() {
            override fun onScanResult(callbackType: Int, result: ScanResult) {
                if (callback !== this) return
                val record = result.scanRecord ?: return
                if (record.serviceUuids?.contains(service) != true && record.getServiceData(service) == null) return
                val address = result.device.address
                val now = android.os.SystemClock.elapsedRealtime()
                if (!reported.containsKey(address) || now - reported.getValue(address) >= 5000) {
                    if (reported.size >= 128 && !reported.containsKey(address)) reported.remove(reported.keys.first())
                    reported[address] = now
                    val hint = record.getServiceData(service)
                    if (hint?.size == 8) channel.invokeMethod("hint", mapOf(
                        "address" to address,
                        "hint" to hint.joinToString("") { "%02x".format(it.toInt() and 255) }))
                    // Dart deduplicates successful registration. Repeated sightings
                    // let a transient getPeripheral failure recover without a rescan.
                    channel.invokeMethod("found", address)
                    channel.invokeMethod("signal", mapOf("address" to address, "rssi" to result.rssi))
                }
            }

            override fun onBatchScanResults(results: MutableList<ScanResult>) {
                results.forEach { onScanResult(ScanSettings.CALLBACK_TYPE_ALL_MATCHES, it) }
            }

            override fun onScanFailed(code: Int) {
                if (callback !== this) return
                if (extended && code == SCAN_FAILED_FEATURE_UNSUPPORTED) {
                    main.post { if (callback === this) scan(service, filtered, false, balanced) }
                    return
                }
                val hint = if (code == 6) "Wait 30 seconds before scanning again." else
                    "Toggle Bluetooth or use Paired phones."
                channel.invokeMethod("failure", "Bluetooth scan failed ($code). $hint")
            }
        }
        callback = listener
        scanner = ble
        val builder = ScanSettings.Builder().setScanMode(
            if (balanced) ScanSettings.SCAN_MODE_BALANCED else ScanSettings.SCAN_MODE_LOW_LATENCY)
            .setReportDelay(0)
        if (Build.VERSION.SDK_INT >= 26 && extended) {
            builder.setLegacy(false)
            builder.setPhy(if (adapter.isLeCodedPhySupported) ScanSettings.PHY_LE_ALL_SUPPORTED else BluetoothDevice.PHY_LE_1M)
        }
        val options = builder.build()
        val filters = if (filtered) listOf(ScanFilter.Builder().setServiceUuid(service).build()) else null
        try {
            ble.startScan(filters, options, listener)
            scanMode = if (Build.VERSION.SDK_INT >= 26 && extended && adapter.isLeCodedPhySupported)
                "1M + Coded" else "1M"
            scanMode += if (balanced) " · balanced" else " · fast"
            // Change duty cycle only when connection state warrants it. Never
            // repeatedly restart scans on every advertisement (Android throttles).
            val adjust = object : Runnable {
                override fun run() {
                    if (callback !== listener) return
                    val connected = RangeSupport.hasLinks()
                    if (connected != balanced) scan(service, filtered, extended, connected)
                    else main.postDelayed(this, 45000)
                }
            }
            scanPowerTask = adjust
            main.postDelayed(adjust, 45000)
        } catch (e: IllegalArgumentException) {
            if (extended) scan(service, filtered, false, balanced) else throw e
        } catch (e: UnsupportedOperationException) {
            if (extended) scan(service, filtered, false, balanced) else throw e
        }
    }

    // A separate private chat using a secure RFCOMM socket between bonded phones.
    // Keep the accept/connect and blocking reads off the Flutter thread.
    private fun listen(result: MethodChannel.Result) {
        val session = generation
        reads.execute {
            val listener = runCatching {
                adapter.listenUsingRfcommWithServiceRecord("Bluetooth Chat", classicId)
            }.getOrNull()
            main.post {
                if (session != generation || listener == null) {
                    runCatching { listener?.close() }
                    if (!disposed) result.error("listen", "Could not listen for paired phones.", null)
                } else {
                    server = listener
                    result.success(null)
                    reads.execute {
                        val peer = runCatching { listener.accept() }.getOrNull()
                        runCatching { listener.close() }
                        main.post {
                            if (session != generation) {
                                runCatching { peer?.close() }
                            } else if (peer == null || runCatching {
                                peer.remoteDevice.bondState == BluetoothDevice.BOND_BONDED
                            }.getOrDefault(false).not()) {
                                runCatching { peer?.close() }
                                channel.invokeMethod("failure", "Pair both phones in Bluetooth settings and retry.")
                            } else {
                                socket = peer
                                read(peer, session)
                            }
                        }
                    }
                }
            }
        }
    }

    private fun connect(address: String, result: MethodChannel.Result) {
        val device = adapter.bondedDevices.first { it.address == address }
        val peer = device.createRfcommSocketToServiceRecord(classicId)
        val session = generation
        socket = peer
        reads.execute {
            val connected = runCatching { peer.connect() }.isSuccess
            main.post {
                if (!connected || session != generation) {
                    runCatching { peer.close() }
                    if (!disposed) result.error("connect", "Start a paired chat on the other phone first.", null)
                } else {
                    result.success(null)
                    read(peer, session)
                }
            }
        }
    }

    private fun read(peer: BluetoothSocket, session: Int) {
        reads.execute {
            val buffer = ByteArray(4096)
            try {
                val input = peer.inputStream
                while (true) {
                    val count = input.read(buffer)
                    if (count < 0) break
                    val bytes = buffer.copyOf(count)
                    main.post {
                        if (session == generation) channel.invokeMethod("data", bytes)
                    }
                }
            } catch (_: Exception) {
                // Closing the socket also wakes a pending read.
            } finally {
                main.post {
                    if (session == generation) channel.invokeMethod("closed", null)
                }
            }
        }
    }

    private fun write(data: ByteArray, result: MethodChannel.Result) {
        val peer = checkNotNull(socket)
        writes.execute {
            val ok = runCatching { peer.outputStream.write(data) }.isSuccess
            main.post {
                if (!disposed) {
                    if (ok) result.success(null)
                    else result.error("write", "Paired phone disconnected.", null)
                }
            }
        }
    }

    private fun stopScan() {
        scanPowerTask?.let { main.removeCallbacks(it) }
        scanPowerTask = null
        val previous = callback
        callback = null
        if (previous != null) runCatching { scanner?.stopScan(previous) }
        scanner = null
        scanMode = "Stopped"
    }

    private fun stop() {
        generation++
        stopScan()
        runCatching { server?.close() }
        runCatching { socket?.close() }
        server = null
        socket = null
    }

    fun dispose() {
        disposed = true
        channel.setMethodCallHandler(null)
        stop()
        activity.stopService(Intent(activity, RelayService::class.java))
        reads.shutdownNow()
        writes.shutdownNow()
    }
}
