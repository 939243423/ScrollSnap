# ScrollSnap Privacy Policy

**Version**: 1.1  
**Effective Date**: November 2, 2026  
**Last Updated**: December 3, 2026  

Welcome to **ScrollSnap**. ScrollSnap is built as an offline-first screenshot stitching utility for iOS. We follow a strict principle of **zero personal data collection, 100% on-device processing, and zero third-party tracking**.

---

### 1. Core Commitment: Your Data Never Leaves Your Device

1. **No Account Required**: You do not need to register, sign in, or submit an email address or phone number.
2. **Zero Analytics or Ad SDKs**: ScrollSnap does not include any third-party advertising, crash analytics, or cross-app tracking SDKs (such as Google AdMob or Firebase Analytics).
3. **No Tracking Identifiers**: We do not request or collect IDFA or track your behavior across apps or websites.

---

### 2. System Permissions & How They Are Used

- **Photo Library Access**: Used solely to read the screenshots or recordings you select for stitching, detect recent consecutive screenshots locally when requested, and save stitched images or 9-grid slices back to your library.
- **Screen Recording (ReplayKit Broadcast Extension)**: Runs inside an isolated iOS sandbox when you start a scrolling screen recording. Frames are processed locally in memory and temporary buffers are cleared immediately when stitching completes.
- **Clipboard (Pasteboard)**: Used to copy finished long screenshots or recognized text directly to your clipboard when requested, and—only when you open Web Capture or tap Paste—to check for a copied web URL locally on your device. Clipboard data is never stored or uploaded.

---

### 3. On-Device Apple Vision & Web Capture

- **Privacy Redaction & OCR**: Auto-redaction (faces/avatars, phone numbers, email addresses) and text selection run 100% locally via Apple's native Vision framework on your device's CPU and Neural Engine.
- **Web Capture (`WKWebView`)**: When you open a URL in Web Capture, your iPhone loads that page directly from its origin via Apple's `WKWebView` to render a full-page image locally. ScrollSnap does not proxy, log, or upload your browsing URLs to external servers. Recent URL shortcuts are stored strictly locally and can be cleared anytime.

---

### 4. In-App Purchases & Payment Privacy

ScrollSnap offers 2 free long screenshots per day, plus optional **Annual Pro** auto-renewable subscriptions and a one-time **Lifetime Pro** purchase. All purchases, verification, and renewals are processed directly by Apple's **StoreKit 2**. We never access or store your payment card numbers or Apple ID credentials.

---

### 5. Data Retention, Deletion & Regional Rights

- Saved history previews and temporary stitching caches stay strictly inside your local App Group sandbox and can be cleared inside **Settings**, or permanently removed by uninstalling the app.
- **International Users (GDPR / CCPA)**: Because ScrollSnap collects, sells, and shares zero personal data on remote servers, there is no remote profile to export or delete.
- **Children's Privacy**: ScrollSnap does not collect personal data from anyone, including minors.

---

### 6. Contact Us

- **Support Email**: `ruohui49@gmail.com`
- **Official Repository**: [https://github.com/939243423/protocol__ScrollSnap](https://github.com/939243423/protocol__ScrollSnap)
