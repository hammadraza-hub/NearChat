# Bluetooth validation

## Mesh chat phone test

Use the same version on three phones with Bluetooth on, the app in the foreground and Nearby permissions granted. In **Nearby → Mesh chat**, use **Link** on A to connect to B and approve on both screens. From B link to C and approve again. Avoid linking A directly to C. Confirm that A and C see one another at two hops. Move the endpoints outside direct radio range while keeping both links to B alive.

1. On A tap **Verify** next to C. Open **Code** on each phone. Compare through an independent channel. Try an incorrect code. Confirm on just one phone and check that the composer remains locked. Enter the matching code on both. Send a private message, photo and voice note. B should have no corresponding conversation or attachment. Check that C can view the image and play the voice note.
2. Leave C on Nearby until delivery, then view the message on C. Expect a single grey tick after sending, two grey ticks upon recipient confirmation and two blue ticks after reading. Fast acknowledgements may skip the intermediate state.
3. Verify A–B and B–C as well. Create a mesh group from A with B and C. Approve both invitations. Send text and media from C. Open the group on just B, then on A. Confirm that the blue ticks require both readers. Check that each message shows the original author.
4. Turn B’s Bluetooth off mid-transfer. Partial files should not enter chat history. Check that the sender eventually shows an unconfirmed message. Reconnect and compare fresh codes. Verify that there is no automatic message replay. Use **Retry** once, confirm one complete copy and reopen the app to check local history.
5. Try declining a link and blocking a participant. Disconnect mesh and check that direct host, scan and paired modes work independently. Repeat with iOS devices when available.

### Mesh behavior

Mesh uses a separate BLE service with simultaneous advertising and discovery, one outgoing link and multiple incoming links. Each pair must approve its link. Neighbours periodically exchange limited routes containing names, installation IDs and path information. Discovery alone does not authenticate a peer. The app selects a shortest known path, retains up to ten other phones and allows up to six intermediate hops. Inactive neighbours expire after roughly a minute. Route changes invalidate affected sessions. There is no store-and-forward queue.

An ephemeral key exchange produces an independent safety code per pair. The app requires local verification plus an encrypted confirmation from the other endpoint before enabling the composer. Each recipient gets a separate encrypted copy, including group invitations and receipts. A relay sees addressing and traffic patterns. It does not need chat keys. A group member receives their own readable copy. History and files are stored locally outside the transport encryption. The custom protocol is experimental and has not undergone independent security review.

For files the sender waits for the receiver at the header and every four full chunks. Receipt of a file is confirmed after integrity validation and a successful local file write. Text delivery indicates acceptance into local chat state. A relay write never counts as recipient delivery. Pending messages need an explicit retry after failure. Read confirmations can resync after verification.

## Direct mode

Ordinary nearby chats use bluetooth_low_energy for GATT and hosting on Android and iOS. Android discovery uses a foreground low-latency scan with software matching of the Bluetooth Chat service UUID. Only matching device addresses cross into Flutter, once per address per scan. The plugin resolves those addresses for the GATT connection. Scanning stops on join, cancellation, failure or after 25 seconds. With no results the app offers another attempt or a paired connection. On Android 11 and earlier, check Location as well as the runtime permission before scanning. The host advertises a service with a writable, notifiable characteristic. The joiner subscribes before sending a request. A host can admit one private guest or up to six group guests. Join requests require approval. Device discovery uses a short suffix of the platform identifier. The display name arrives in the request.

Control messages use newline-delimited JSON. GATT writes and notifications are serialized, capped at the reported maximum and at 512 bytes on Android or 244 bytes on iOS. The fallback is 20 bytes. A bounded decoder reassembles partial frames. Local message IDs deduplicate retries. Acknowledgements indicate in-memory acceptance, not durable storage or a read receipt. A timeout shows Unconfirmed and offers retry while connected. Groups relay via the host and do not replay old history to new guests.

## Paired Android devices

Both users must choose Paired phones. This mode is for private Android chats only. It uses a separate secure Bluetooth Classic RFCOMM service UUID, one bonded peer and a single socket per session. The host accepts a socket in a worker thread. A chat still requires an approved Bluetooth Chat request. The list comes from Android's saved Bluetooth devices, so appearing there does not guarantee a phone is running the app. Socket reads go through the same bounded frame decoder. The host starts a new session after disconnecting.

## Media protocol

The sender announces a file ID, type, byte count, duration and SHA-256 digest. The maximum file size is 192 KiB. New photos use adaptive JPEG compression with a 20 KiB budget. Voice notes target 16 kb/s mono at 16 kHz. Existing attachments and imported audio keep their stored bytes.

Each link advertises binaryMedia version 1 in the join request and approval. When supported by the destination, a chunk starts with a zero byte, a 32-character hexadecimal message ID, the decimal byte offset, a colon and up to 2,048 bytes of payload. Payload bytes 10 and 27 are escaped with byte 27 followed by the byte XOR 32. A newline ends each frame. Legacy peers receive JSON chunks with base64 data. The sender can also use JSON when escaping frequent special bytes would increase the size. The host selects the encoding separately for each group recipient. Each link sends one attachment at a time and ordinary messages can be sent between data packets. The receiver drops incomplete transfers after two minutes of inactivity or when a peer disconnects. It checks the length, file signature and digest before writing the media and acknowledging receipt. Digest checks help detect corruption. They do not verify identity.

Media is stored in the private attachments directory by digest. History contains file references. Deleting a chat removes attachments no longer referenced in other chats. The host relays completed group transfers to the other connected members. The host collects participant receipts for each relayed file.

## Delivery and read acknowledgements

An outgoing message stores the intended peers' stable IDs. The receiver responds with `ack` on acceptance. A visible incoming bubble triggers `read` once at least half of it (or half of the viewport for a taller bubble) is visible on the current route while the application is resumed. A `readOk` clears the local resend flag. Duplicate receipts are idempotent. Stored history retains tick state between launches.

For a guest message, the host’s initial `ack` earns one tick. The host sends `allDelivered` after the other intended guests acknowledge. It sends `allRead` once those guests and the host have seen the message. The audience snapshot excludes later joiners. A disconnect, a missing acknowledgement, or a peer on an older version can leave a receipt incomplete. No receipt or message payload goes to Firebase.

## Device checks still required

Test both regular and paired Android chats with two physical phones. Test Android–Android, iPhone–iPhone and cross-platform in both host roles. Disable internet and verify first launch, host discovery, reject/approve, both directions of text, long Urdu and emoji messages, group joins, disconnection, retry and local restart. Test camera and gallery selection, cancel, pinch zoom, audio file selection, microphone denial, voice preview and playback. Interrupt a transfer and retry. Check Bluetooth disabled, permission denial and devices without peripheral support. Keep both apps visible. Direct and paired modes use self-asserted identities without end-to-end authentication. Chat history stays on the phone.
