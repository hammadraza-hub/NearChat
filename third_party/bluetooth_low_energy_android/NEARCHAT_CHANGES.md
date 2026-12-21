# NearChat Android range extension

Vendored from bluetooth_low_energy_android 6.2.1. Original LICENSE is retained.
Only the Android implementation is overridden; iOS and other platforms keep
the upstream dependency.

- Initiate LE connections with 1M and Coded PHY when locally supported.
- Request Coded S8 on both GATT roles; report actual negotiated TX/RX PHY.
- Keep legacy connectable advertising active at high requested TX power.
- Add a second connectable Coded advertising set when supported. Failure of
  this optional set leaves the legacy advertisement running.
- RangeSupport contains local diagnostics only, with no message content.

Controller support, available advertising sets, and the remote phone determine
actual behavior. These changes do not configure Bluetooth Classic range.
