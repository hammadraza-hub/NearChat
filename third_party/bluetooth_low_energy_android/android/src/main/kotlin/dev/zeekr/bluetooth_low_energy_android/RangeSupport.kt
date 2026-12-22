package dev.zeekr.bluetooth_low_energy_android

import android.annotation.SuppressLint
import android.bluetooth.BluetoothAdapter
import android.bluetooth.BluetoothDevice
import android.bluetooth.BluetoothGatt
import android.bluetooth.le.*
import android.os.Build
import java.util.concurrent.ConcurrentHashMap

/** NearChat extension. No message content is retained in diagnostics. */
object RangeSupport {
    // Rotates each BLE session. Public lookup hint only, not an identity proof.
    @Volatile var discoveryHint: ByteArray? = null
    private val links = ConcurrentHashMap<String, String>()
    @Volatile var advertising = "Legacy 1M"
    fun phy(address: String, tx: Int, rx: Int, status: Int) {
        if (status != BluetoothGatt.GATT_SUCCESS) return
        fun label(value: Int) = when (value) {
            BluetoothDevice.PHY_LE_CODED -> "Coded"
            BluetoothDevice.PHY_LE_2M -> "2M"
            else -> "1M"
        }
        links.replace(address, "TX ${label(tx)} / RX ${label(rx)}")
    }
    fun connected(address: String) {
        links[address] = if (Build.VERSION.SDK_INT >= 26) "Negotiating" else "TX 1M / RX 1M"
    }
    fun disconnected(address: String) { links.remove(address) }
    fun hasLinks() = links.isNotEmpty()
    fun snapshot(): Map<String, Any> = mapOf(
        "advertising" to advertising,
        "links" to links.values.toList()
    )
}

/** A second, optional connectable Coded advertisement. Legacy stays active. */
@SuppressLint("MissingPermission")
class RangeAdvertiser(private val adapter: BluetoothAdapter) {
    private var callback: AdvertisingSetCallback? = null

    fun start(data: AdvertiseData) {
        if (Build.VERSION.SDK_INT < 26 || !adapter.isLeCodedPhySupported ||
            !adapter.isLeExtendedAdvertisingSupported || callback != null) return
        val advertiser = adapter.bluetoothLeAdvertiser ?: return
        val listener = object : AdvertisingSetCallback() {
            override fun onAdvertisingSetStarted(set: AdvertisingSet?, txPower: Int, status: Int) {
                if (callback !== this) {
                    runCatching { advertiser.stopAdvertisingSet(this) }
                    return
                }
                RangeSupport.advertising = if (status == ADVERTISE_SUCCESS)
                    "Legacy 1M + Coded" else "Legacy 1M (Coded unavailable: $status)"
            }
        }
        callback = listener
        try {
            val parameters = AdvertisingSetParameters.Builder()
                .setLegacyMode(false).setConnectable(true).setScannable(false)
                .setPrimaryPhy(BluetoothDevice.PHY_LE_CODED)
                .setSecondaryPhy(BluetoothDevice.PHY_LE_CODED)
                .setInterval(AdvertisingSetParameters.INTERVAL_MEDIUM)
                .setTxPowerLevel(AdvertisingSetParameters.TX_POWER_HIGH).build()
            advertiser.startAdvertisingSet(parameters, data, null, null, null, listener)
        } catch (_: Exception) {
            runCatching { advertiser.stopAdvertisingSet(listener) }
            callback = null
            RangeSupport.advertising = "Legacy 1M (Coded unavailable)"
        }
    }

    fun stop() {
        if (Build.VERSION.SDK_INT >= 26) {
            val old = callback
            callback = null
            if (old != null) runCatching { adapter.bluetoothLeAdvertiser?.stopAdvertisingSet(old) }
        }
        RangeSupport.advertising = "Stopped"
    }
}
