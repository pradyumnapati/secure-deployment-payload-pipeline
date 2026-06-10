# Asymmetric Cryptographic Payload Transport

## Overview

This repository contains a utility engineered to securely transport sensitive payloads between a Linux build environment (Sender) and a Windows target environment (Receiver).

The tool assumes the transport layer (HTTP) is actively monitored and explicitly untrusted, relying entirely on a strict asymmetric cryptographic verification sequence to guarantee data confidentiality and origin authenticity.

## Core Architecture

* **Symmetric Encryption:** Bulk payload data is secured using an ephemeral AES-256-CBC session key.
* **Asymmetric Key Wrapping:** The ephemeral AES key is securely transported within an RSA-4096 digital envelope, locked to the target environment's public key.
* **Cryptographic Integrity & Authentication:** A SHA-256 digest is generated over the deployment manifest (encrypted payload, encrypted session key, and initialization vector). The resulting SHA-256 digest is signed with the sender's RSA-4096 private key to guarantee origin authenticity.
* **Strict Signature Validation:** The receiving script enforces a hard execution gate. Decryption of the digital envelope and payload only occurs if the sender's asymmetric signature is mathematically verified.
* **Anti-Replay Timestamping:** The signed manifest includes a strict Unix timestamp. The receiver validates this timestamp against its local system clock (+/- 60 second window) to reject replay attempts outside the permitted timestamp window.
* **Automated Artifact Cleanup:** Utilizes Linux `shred` primitives to attempt automated deletion of plaintext keys, decrypted manifests, and temporary artifacts post-execution.

## Threat Model & Security Boundaries

* **The Network is Hostile:** The HTTP transport layer is assumed to be compromised. The system transmits only encrypted blobs and public keys.
* **Out-of-Band Key Exchange Dependency:** The system relies entirely on the absolute integrity of the initial manual transfer of the public keys. If this Out-of-Band exchange is compromised, the pipeline is compromised.
* **Untrusted Subnet DOS:** The untrusted HTTP deployment server lacks rate-limiting and binds to the bridged interface, leaving the build environment vulnerable to basic Denial of Service attacks from the local subnet.

## Limitations & Future Work

* **Hardware Abstraction vs. Memory Sanitization:** While the tool utilizes `shred` for automated cleanup, modern SSD Flash Translation Layers (FTL) and wear-leveling algorithms bypass software-level block overwriting. The OS cannot physically force an overwrite, leaving plaintext artifacts potentially recoverable in unallocated space.
* **Next Iteration:** A production-grade implementation of this tool would completely avoid writing decrypted payloads to non-volatile memory by mounting a volatile RAM disk (`tmpfs` on Linux or a Windows equivalent) for the decryption and execution phases.

## Prerequisites

Ensure the following dependencies are installed and properly configured on both environments:

* **Strict NTP Clock Synchronization:** Both the Sender and Receiver system clocks MUST be synchronized. Clock drift exceeding 60 seconds will permanently fail the anti-replay execution gate.
* **OpenSSL** (v1.1.1 or higher)
* **Bash Environment:** Execution on the Windows Receiver strictly requires **Git Bash** or **WSL**.
* **cURL**
* **Python 3** (Required on the Sender for the HTTP deployment server)

---

## Deployment & Execution

### Directory Structure

Before execution, ensure your environment directories are staged exactly like this:

**Sender (Linux)**

```text
Sender/
├── encrypt_and_sign.sh
├── load.txt
├── rsa_signing_private_key.pem
├── rsa_signing_public_key.pem
└── rsa_transport_public_key.pem
```

**Receiver (Windows)**

```text
Receiver/
├── verify_and_decrypt.sh
├── rsa_transport_private_key.pem
├── rsa_transport_public_key.pem
└── rsa_signing_public_key.pem
```

### 1. Key Provisioning (Required First Run)

**On the Sender (Linux): Generate the Identity Pair**

```bash
openssl genpkey -algorithm RSA -out rsa_signing_private_key.pem -pkeyopt rsa_keygen_bits:4096
openssl rsa -pubout -in rsa_signing_private_key.pem -out rsa_signing_public_key.pem
```

**On the Receiver (Windows): Generate the Transport Pair**

```bash
openssl genpkey -algorithm RSA -out rsa_transport_private_key.pem -pkeyopt rsa_keygen_bits:4096
openssl rsa -pubout -in rsa_transport_private_key.pem -out rsa_transport_public_key.pem
```

> **Note:** Manually transfer `rsa_transport_public_key.pem` to the Sender, and `rsa_signing_public_key.pem` to the Receiver prior to runtime. Private keys MUST never leave their respective environments.

### 2. Sender Pipeline (Build Environment)

Place your payload (`load.txt`) in the root directory alongside the required keys.

```bash
chmod +x encrypt_and_sign.sh
./encrypt_and_sign.sh
```

> ***CRITICAL EXECUTION WINDOW:** Upon generating the package, the sender spins up a Python HTTP deployment server. To enforce the anti-replay architecture, this server is hardcoded to self-terminate in exactly **65 seconds**. You must execute Step 3 before this window closes.*

### 3. Receiver Pipeline (Target Environment)

Execute the receiver script immediately. You will be prompted to enter the Bridged IP address of the deployment server.

```bash
chmod +x verify_and_decrypt.sh
./verify_and_decrypt.sh
```

---

## Troubleshooting

* **`Connection Refused` / Network Hang:** Ensure the Linux VM network adapter is set to **Bridged**, not NAT. The Python server may have also timed out if the 65-second window was exceeded.
* **`REPLAY ATTACK DETECTED`:** The payload was intercepted and replayed, or your system clocks are experiencing drift. Verify strict NTP synchronization on both host and VM.
* **`Signature Verification Failed`:** The payload was tampered with in transit or the wrong public key is present. Network artifacts are automatically purged.
* **`command not found: \r`:** If executing on Windows via Git Bash, ensure the `.sh` files are saved with Unix (LF) line endings, not Windows (CRLF).

---

## Disclaimer & Licensing

**Security Warning:** This pipeline was engineered as an academic exercise for applied cryptography. It has not undergone a formal cryptographic audit. Do not use this to secure production infrastructure without implementing proper Key Management Systems (KMS) and executing payloads entirely in volatile memory.

*This project is provided under the MIT License.*

