# Bluetooth validation

Ordinary nearby chats use bluetooth_low_energy for GATT and hosting on Android and iOS. Android discovery uses a foreground low-latency scan with software matching of the NearChat service UUID. Only matching device addresses cross into Flutter, once per address per scan. The plugin resolves those addresses for the GATT connection. Scanning stops on join, cancellation, failure or after 25 seconds. With no results the app offers another attempt or a paired connection. On Android 11 and earlier, check Location as well as the runtime permission before scanning. The host advertises a service with a writable, notifiable characteristic. The joiner subscribes before sending a request. A host can admit one private guest or up to six group guests. Join requests require approval. Device discovery uses a short suffix of the platform identifier. The display name arrives in the request.

Frames are newline-delimited JSON over serialized GATT writes or notifications using up to 244 bytes per operation with a fallback of 20 bytes. A bounded decoder reassembles UTF-8. Local message IDs deduplicate retries. Acknowledgements indicate in-memory acceptance, not durable storage or a read receipt. A timeout shows Unconfirmed and offers retry while connected. Groups relay via the host and do not replay old history to new guests.

## Paired Android devices

Both users must choose Paired phones. This mode is for private Android chats only. It uses a separate secure Bluetooth Classic RFCOMM service UUID, one bonded peer and a single socket per session. The host accepts a socket in a worker thread. A chat still requires an approved NearChat request. The list comes from Android's saved Bluetooth devices, so appearing there does not guarantee a phone is running the app. Socket reads go through the same bounded frame decoder. The host starts a new session after disconnecting.

## Media protocol

The sender announces a file ID, type, byte count, duration and SHA-256 digest. The maximum file size is 192 KiB. Each data packet contains a byte offset and up to 2,048 raw bytes encoded in base64. Each link sends one attachment at a time and ordinary messages can be sent between data packets. The receiver drops incomplete transfers after two minutes of inactivity or when a peer disconnects. It checks the length, file signature and digest before writing the media and acknowledging receipt. Digest checks help detect corruption. They do not verify identity.

Media is stored in the private attachments directory by digest. History contains file references. Deleting a chat removes attachments no longer referenced in other chats. The host relays completed group transfers to the other connected members. The host collects participant receipts for each relayed file.

## Delivery and read acknowledgements

An outgoing message stores the intended peers' stable IDs. The receiver responds with `ack` on acceptance. A visible incoming bubble triggers `read` once at least half of it (or half of the viewport for a taller bubble) is visible on the current route while the application is resumed. A `readOk` clears the local resend flag. Duplicate receipts are idempotent. Stored history retains tick state between launches.

For a guest message, the host’s initial `ack` earns one tick. The host sends `allDelivered` after the other intended guests acknowledge. It sends `allRead` once those guests and the host have seen the message. The audience snapshot excludes later joiners. A disconnect, a missing acknowledgement, or a peer on an older version can leave a receipt incomplete. No receipt or message payload goes to Firebase.

## Device checks still required

Test both regular and paired Android chats with two physical phones. Test Android–Android, iPhone–iPhone and cross-platform in both host roles. Disable internet and verify first launch, host discovery, reject/approve, both directions of text, long Urdu and emoji messages, group joins, disconnection, retry and local restart. Test camera and gallery selection, cancel, pinch zoom, audio file selection, microphone denial, voice preview and playback. Interrupt a transfer and retry. Check Bluetooth disabled, permission denial and devices without peripheral support. Keep both apps visible. Identity is self-asserted, connections are not authenticated end to end, and chats stay on the phone.
