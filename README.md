# Zero-Trust Cryptographic Deployment Pipeline

## Overview
This repository contains a cross-platform, zero-trust deployment pipeline engineered to transport sensitive payloads across hostile networks. Utilizing a hybrid cryptographic architecture, the system ensures data confidentiality, origin authenticity, and strict memory sanitization post-execution. 

The pipeline bridges a Linux build environment (Sender) and a Windows target environment (Receiver), operating under the assumption that the transport layer (HTTP) is actively monitored and explicitly untrusted.

## Core Architecture
* **Symmetric Encryption:** Bulk payload data is secured using an ephemeral AES-256-CBC session key.
* **Asymmetric Key Wrapping:** The ephemeral AES key is securely transported within an RSA-4096 digital envelope, locked by the target environment's public key.
* **Cryptographic Integrity & Authentication:** A SHA-256 hash maps the deployment manifest (encrypted payload, encrypted session key, and initialization vector). This manifest is signed with the sender's RSA-4096 private key to guarantee origin authenticity and prevent man-in-the-middle tampering.
* **Zero-Trust Decryption Gate:** The receiving script enforces a strict signature validation sequence. Decryption of the digital envelope and payload only occurs if the asymmetric signature is mathematically verified.
* **Anti-Forensic Sanitization:** Utilizes Linux `shred` primitives to attempt secure deletion of plaintext keys, decrypted manifests, and temporary artifacts immediately upon successful execution or signature failure. *(Note: Hardware-level wear-leveling on modern SSDs may limit the efficacy of software-level shredding.)*

## Threat Model & Known Security Boundaries
* **The Network is Hostile:** The HTTP transport layer is assumed to be compromised. The system transmits only encrypted blobs and public keys.
* **Out-of-Band Key Exchange Dependency:** The Zero-Trust gate relies entirely on the absolute integrity of the initial manual transfer of the public keys. If this Out-of-Band exchange is compromised, the pipeline is compromised.
* **Lack of Cryptographic Freshness (Replay Vulnerability):** The current manifest architecture lacks a nonce or timestamp. An attacker who captures a valid transfer could theoretically replay the encrypted payload and its valid signature at a later date.
* **Untrusted Subnet DOS:** The untrusted HTTP deployment server lacks rate-limiting and binds to the bridged interface, leaving the build environment vulnerable to basic Denial of Service attacks from the local subnet.
* **Tamper-Evident Purging:** Any modification to the payload in transit results in a fail-fast signature rejection, triggering an immediate secure purge of all temporary network assets.

## Prerequisites
Ensure the following dependencies are installed on both environments:
* OpenSSL (v1.1.1 or higher)
* Bash (Git Bash/WSL on Windows)
* cURL
* Python 3 (For the untrusted deployment server)

---

## Deployment & Execution

### 1. Key Provisioning (Required First Run)
Before executing the pipeline, you must generate the strict asymmetric key pairs. 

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
*Note: Manually transfer `rsa_transport_public_key.pem` to the Sender, and `rsa_signing_public_key.pem` to the Receiver prior to runtime. The private keys MUST never leave their respective environments.*

### 2. Sender Pipeline (Build Environment)
Place your payload (`load.txt`) in the root directory alongside the required keys. 

```bash
chmod +x encrypt_and_sign.sh
./encrypt_and_sign.sh
```
*This will generate the ephemeral keys, encrypt the payload, sign the manifest, shred the plaintext memory, and spin up a listening HTTP server on Port 8000.*

### 3. Receiver Pipeline (Target Environment)
Execute the receiver script. You will be prompted to enter the Bridged IP address of the deployment server.

```bash
chmod +x verify_and_decrypt.sh
./verify_and_decrypt.sh
```

### 4. Verification
The receiver will perform a pre-flight `curl` network handshake with a strict 3-second timeout. Upon successful connection, it will pull the assets, verify the SHA-256 signature, unwrap the envelope, and decrypt the payload to `decrypted_payload.txt`.

---

## Troubleshooting

* **`Connection Refused` / Network Hang:** Ensure the Linux VM network adapter is set to **Bridged**, not NAT. The Windows host cannot route traffic inward to a NAT-isolated VM.
* **`Signature Verification Failed`:** The payload was tampered with in transit, or the wrong public key is present on the receiver. The script will automatically purge the network artifacts.
* **`command not found: \r`:** If executing on Windows via Git Bash, ensure the `.sh` files are saved with Unix (LF) line endings, not Windows (CRLF).

## Disclaimer
This pipeline was engineered as an architectural proof-of-concept for zero-trust environments. Do not use this to secure production infrastructure without conducting a formal cryptographic audit and implementing proper Key Management Systems (KMS).
