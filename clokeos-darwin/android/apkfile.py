"""APK-Dateien lesen und prüfen, nur mit der Python-Standardbibliothek (ClokeOS' Python hat kein ssl/cryptography).

  verify_jar(zip, namen)   JAR-Signatur (PKCS#7): F-Droids entry.jar und alte APKs (Schema v1)
  verify_apk(pfad)         Android-Signatur v3/v2, sonst v1; liefert die SHA-256-Fingerabdrücke der Unterzeichner
  read_apk(pfad)           Paketname, Version, SDK, Name, Symbol, Ausrichtung, Prozessoren

Alles, was nicht einwandfrei aufgeht, ist ein BadSignature oder ValueError; es gibt kein "ungeprüft, aber weiter".
"""
import base64
import hashlib
import re
import struct
import zipfile


class BadSignature(Exception):
    pass


# ---------------------------------------------------------------- DER
def der(b, i):
    """(Tag, Anfang des Inhalts, Ende des Inhalts) des Elements bei i."""
    tag, n = b[i], b[i + 1]
    i += 2
    if n & 0x80:
        k = n & 0x7F
        if not 0 < k <= 4:
            raise BadSignature("unsupported DER length")
        n = int.from_bytes(b[i:i + k], "big")
        i += k
    if i + n > len(b):
        raise BadSignature("truncated DER element")
    return tag, i, i + n


def kids(b, start, end):
    """Kindelemente als (Tag, Elementanfang, Inhaltsanfang, Inhaltsende)."""
    out = []
    while start < end:
        tag, a, e = der(b, start)
        out.append((tag, start, a, e))
        start = e
    return out


def _seq(b, el):
    return kids(b, el[2], el[3])


OID = {bytes.fromhex(k): v for k, v in {
    "2b0e03021a": "sha1", "608648016503040201": "sha256", "608648016503040202": "sha384", "608648016503040203": "sha512",
    "2a864886f70d010101": "rsa", "2a8648ce3d0201": "ec", "2a8648ce380401": "dsa",
    "2a8648ce3d030107": "p256", "2b81040022": "p384", "2b81040023": "p521",
    "2a864886f70d010904": "messageDigest", "2a864886f70d01010a": "pss"}.items()}
DIGEST_PREFIX = {"sha1": "3021300906052b0e03021a05000414", "sha256": "3031300d060960864801650304020105000420",
                 "sha384": "3041300d060960864801650304020205000430", "sha512": "3051300d060960864801650304020305000440"}


def _int(b, el):
    return int.from_bytes(b[el[2]:el[3]], "big")


class Cert:
    def __init__(self, raw):
        self.raw = raw
        self.sha256 = hashlib.sha256(raw).hexdigest()
        tbs = _seq(raw, _seq(raw, (0, 0) + der(raw, 0)[1:])[0])
        if tbs[0][0] == 0xA0:
            tbs = tbs[1:]
        self.serial = raw[tbs[0][2]:tbs[0][3]]
        self.issuer = raw[tbs[2][1]:tbs[2][3]]
        spki = tbs[5]
        self.spki = raw[spki[1]:spki[3]]


# ---------------------------------------------------------------- Signaturen
CURVES = {  # p, a, b, n, Gx, Gy
    "p256": (0xffffffff00000001000000000000000000000000ffffffffffffffffffffffff, -3,
             0x5ac635d8aa3a93e7b3ebbd55769886bc651d06b0cc53b0f63bce3c3e27d2604b,
             0xffffffff00000000ffffffffffffffffbce6faada7179e84f3b9cac2fc632551,
             0x6b17d1f2e12c4247f8bce6e563a440f277037d812deb33a0f4a13945d898c296,
             0x4fe342e2fe1a7f9b8ee7eb4a7c0f9e162bce33576b315ececbb6406837bf51f5),
    "p384": (0xfffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffffeffffffff0000000000000000ffffffff, -3,
             0xb3312fa7e23ee7e4988e056be3f82d19181d9c6efe8141120314088f5013875ac656398d8a2ed19d2a85c8edd3ec2aef,
             0xffffffffffffffffffffffffffffffffffffffffffffffffc7634d81f4372ddf581a0db248b0a77aecec196accc52973,
             0xaa87ca22be8b05378eb1c71ef320ad746e1d3b628ba79b9859f741e082542a385502f25dbf55296c3a545e3872760ab7,
             0x3617de4a96262c6f5d9e98bf9292dc29f8f41dbd289a147ce9da3113b5f0b8c00a60b1ce1d7e819d7a431d7c90ea0e5f),
}


def _ec_add(P, Q, p, a):
    if P is None or Q is None:
        return P or Q
    if P[0] == Q[0]:
        if (P[1] + Q[1]) % p == 0:
            return None
        m = (3 * P[0] * P[0] + a) * pow(2 * P[1], -1, p) % p
    else:
        m = (Q[1] - P[1]) * pow(Q[0] - P[0], -1, p) % p
    x = (m * m - P[0] - Q[0]) % p
    return x, (m * (P[0] - x) - P[1]) % p


def _ec_mul(k, P, p, a):
    R = None
    while k:
        if k & 1:
            R = _ec_add(R, P, p, a)
        P = _ec_add(P, P, p, a)
        k >>= 1
    return R


def _mgf1(seed, n, h):
    out = b""
    i = 0
    while len(out) < n:
        out += hashlib.new(h, seed + struct.pack(">I", i)).digest()
        i += 1
    return out[:n]


def check_signature(spki, h, sig, msg, pss=False):
    """Prüft sig über msg mit dem öffentlichen Schlüssel (SubjectPublicKeyInfo); wirft BadSignature."""
    alg, bits = _seq(spki, (0, 0) + der(spki, 0)[1:])
    alg = _seq(spki, alg)
    kind = OID.get(spki[alg[0][2]:alg[0][3]])
    key = spki[bits[2] + 1:bits[3]]
    digest = hashlib.new(h, msg).digest()
    if kind == "rsa":
        n, e = (_int(key, x) for x in _seq(key, (0, 0) + der(key, 0)[1:]))
        k = (n.bit_length() + 7) // 8
        s = int.from_bytes(sig, "big")
        if n.bit_length() < 1024 or len(sig) != k or s >= n:
            raise BadSignature("bad RSA signature size")
        em = pow(s, e, n).to_bytes(k, "big")
        if not pss:
            tail = bytes.fromhex(DIGEST_PREFIX[h]) + digest
            if em == b"\0\1" + b"\xff" * (k - 3 - len(tail)) + b"\0" + tail and k >= len(tail) + 11:
                return
            raise BadSignature("RSA signature does not match")
        hl = len(digest)
        bits_ = n.bit_length() - 1
        em = em[-((bits_ + 7) // 8):]
        db, hh = em[:-hl - 1], em[-hl - 1:-1]
        db = bytes(x ^ y for x, y in zip(db, _mgf1(hh, len(db), h)))
        db = bytes([db[0] & (0xFF >> (8 * len(em) - bits_))]) + db[1:]
        salt = db[-hl:]
        if em[-1] == 0xBC and db[:-hl] == b"\0" * (len(db) - hl - 1) + b"\1" and hashlib.new(h, b"\0" * 8 + digest + salt).digest() == hh:
            return
        raise BadSignature("RSA-PSS signature does not match")
    r, s = (_int(sig, x) for x in _seq(sig, (0, 0) + der(sig, 0)[1:]))
    if kind == "ec":
        curve = CURVES.get(OID.get(spki[alg[1][2]:alg[1][3]]))
        if not curve or key[0] != 4:
            raise BadSignature("unsupported elliptic curve")
        p, a, b, n, gx, gy = curve
        z = int.from_bytes(digest, "big") >> max(0, len(digest) * 8 - n.bit_length())
        half = (len(key) - 1) // 2
        Q = int.from_bytes(key[1:1 + half], "big"), int.from_bytes(key[1 + half:], "big")
        if not (0 < r < n and 0 < s < n) or (Q[1] ** 2 - Q[0] ** 3 - a * Q[0] - b) % p:
            raise BadSignature("bad ECDSA signature")
        w = pow(s, -1, n)
        R = _ec_add(_ec_mul(z * w % n, (gx, gy), p, a), _ec_mul(r * w % n, Q, p, a), p, a)
        if R and R[0] % n == r:
            return
        raise BadSignature("ECDSA signature does not match")
    if kind == "dsa":
        p, q, g = (_int(spki, x) for x in _seq(spki, alg[1]))
        y = _int(key, (0, 0) + der(key, 0)[1:])
        z = int.from_bytes(digest, "big") >> max(0, len(digest) * 8 - q.bit_length())
        if not (0 < r < q and 0 < s < q):
            raise BadSignature("bad DSA signature")
        w = pow(s, -1, q)
        if pow(g, z * w % q, p) * pow(y, r * w % q, p) % p % q == r:
            return
        raise BadSignature("DSA signature does not match")
    raise BadSignature("unsupported key type")


def verify_pkcs7(p7, data):
    """Abgesetzte PKCS#7-Signatur über data prüfen; liefert das Zertifikat des Unterzeichners."""
    top = _seq(p7, (0, 0) + der(p7, 0)[1:])
    sd = _seq(p7, _seq(p7, top[1])[0])
    certs = [Cert(p7[c[1]:c[3]]) for el in sd if el[0] == 0xA0 for c in _seq(p7, el)]
    signers = _seq(p7, sd[-1])
    if len(signers) != 1:
        raise BadSignature("expected exactly one signer")
    f = _seq(p7, signers[0])
    issuer, serial = _seq(p7, f[1])
    cert = next((c for c in certs if c.serial == p7[serial[2]:serial[3]] and c.issuer == p7[issuer[1]:issuer[3]]), None)
    if not cert:
        raise BadSignature("signer certificate is missing")
    dig = _seq(p7, f[2])[0]
    h = OID.get(p7[dig[2]:dig[3]])
    if h not in DIGEST_PREFIX:
        raise BadSignature("unsupported digest algorithm")
    msg, i = data, 3
    if f[3][0] == 0xA0:       # signierte Attribute: die Signatur gilt ihnen, und sie nennen den Hash der Daten
        i = 4
        msg = b"\x31" + p7[f[3][1] + 1:f[3][3]]
        want = None
        for at in _seq(p7, f[3]):
            oid, val = _seq(p7, at)
            if OID.get(p7[oid[2]:oid[3]]) == "messageDigest":
                v = _seq(p7, val)[0]
                want = p7[v[2]:v[3]]
        if want != hashlib.new(h, data).digest():
            raise BadSignature("signed digest does not match the data")
    sigalg = _seq(p7, f[i])[0]
    sig = p7[f[i + 1][2]:f[i + 1][3]]
    check_signature(cert.spki, h, sig, msg, pss=OID.get(p7[sigalg[2]:sigalg[3]]) == "pss")
    return cert


# ---------------------------------------------------------------- JAR-Signatur (v1)
def _manifest(b):
    """Abschnitte einer MANIFEST.MF/.SF: [(Attribute)], der erste ist der Kopf."""
    text = b.replace(b"\r\n", b"\n").replace(b"\r", b"\n").replace(b"\n ", b"")
    out = []
    for sec in re.split(rb"\n\n+", text.strip(b"\n")):
        d = {}
        for line in sec.split(b"\n"):
            k, _, v = line.partition(b": ")
            if k:
                if k.lower() in d:
                    raise BadSignature("duplicate manifest attribute")
                d[k.lower()] = v
        out.append(d)
    return out


def _digest_of(d, suffix, weak):
    for name, h in (("sha-512", "sha512"), ("sha-384", "sha384"), ("sha-256", "sha256")) + ((("sha1", "sha1"), ("sha-1", "sha1")) if weak else ()):
        v = d.get(f"{name}-digest{suffix}".encode())
        if v:
            return h, base64.b64decode(v)
    raise BadSignature("no usable digest in the manifest")


def _names(z):
    names = [i.filename for i in z.infolist()]
    if len(names) != len(set(names)):
        raise BadSignature("duplicate names in the archive")
    return names


def verify_jar(z, only=None, weak=False):
    """Signatur eines JARs prüfen (alle Einträge oder nur die genannten). Liefert die Zertifikate der Unterzeichner."""
    names = _names(z)
    sfs = [n for n in names if re.fullmatch(r"META-INF/[^/]+\.SF", n, re.I)]
    if not sfs or "META-INF/MANIFEST.MF" not in names:
        raise BadSignature("not signed")
    mf = z.read("META-INF/MANIFEST.MF")
    certs = []
    for sf in sfs:
        block = next((n for n in names if n[:-len(n.rpartition(".")[2])] == sf[:-2] and n.rpartition(".")[2].upper() in ("RSA", "DSA", "EC")), None)
        if not block:
            raise BadSignature(f"{sf} has no signature block")
        body = z.read(sf)
        certs.append(verify_pkcs7(z.read(block), body))
        head = _manifest(body)[0]
        if head.get(b"x-android-apk-signed"):
            raise BadSignature("the APK says it has a v2/v3 signature, but that signature is missing")
        h, want = _digest_of(head, "-manifest", weak)
        if hashlib.new(h, mf).digest() != want:
            raise BadSignature("MANIFEST.MF does not match its signature")
    secs = {d[b"name"].decode(errors="replace"): d for d in _manifest(mf)[1:] if b"name" in d}
    for n in only or [x for x in names if not x.endswith("/") and not re.fullmatch(r"META-INF/([^/]+\.(SF|RSA|DSA|EC)|MANIFEST\.MF)", x, re.I)]:
        if n not in secs:
            raise BadSignature(f"{n} is not covered by the signature")
        h, want = _digest_of(secs[n], "", weak)
        if hashlib.new(h, z.read(n)).digest() != want:
            raise BadSignature(f"{n} does not match its signature")
    return certs


# ---------------------------------------------------------------- APK-Signatur v2/v3
V2, V3, V31 = 0x7109871A, 0xF05368C0, 0x1B93AD61
ALGS = {0x0101: ("sha256", True), 0x0102: ("sha512", True), 0x0103: ("sha256", False), 0x0104: ("sha512", False),
        0x0201: ("sha256", False), 0x0202: ("sha512", False), 0x0301: ("sha256", False)}


def _lp(b):
    """Folge längenpräfixierter Stücke."""
    out, i = [], 0
    while i < len(b):
        if i + 4 > len(b):
            raise BadSignature("damaged signing block")
        n = struct.unpack_from("<I", b, i)[0]
        if i + 4 + n > len(b):
            raise BadSignature("damaged signing block")
        out.append(b[i + 4:i + 4 + n])
        i += 4 + n
    return out


def _take(b, i=0):
    n = struct.unpack_from("<I", b, i)[0]
    if i + 4 + n > len(b):
        raise BadSignature("damaged signing block")
    return b[i + 4:i + 4 + n], i + 4 + n


def signing_block(f):
    """(Blöcke {id: wert}, Anfang des Blocks, Anfang des Zentralverzeichnisses, Anfang des Endeintrags); Blöcke None ohne Signaturblock."""
    f.seek(0, 2)
    size = f.tell()
    f.seek(max(0, size - 65557))
    tail = f.read()
    i = tail.rfind(b"PK\5\6")
    while i >= 0 and i + 22 + struct.unpack_from("<H", tail, i + 20)[0] != len(tail):
        i = tail.rfind(b"PK\5\6", 0, i)
    if i < 0:
        raise ValueError("not a zip file")
    eocd = size - len(tail) + i
    cd = struct.unpack_from("<I", tail, i + 16)[0]
    if cd + struct.unpack_from("<I", tail, i + 12)[0] != eocd:
        raise ValueError("damaged zip file")
    if cd < 32:
        return None, cd, cd, eocd
    f.seek(cd - 24)
    foot = f.read(24)
    if foot[8:] != b"APK Sig Block 42":
        return None, cd, cd, eocd
    n = struct.unpack_from("<Q", foot)[0]
    start = cd - n - 8
    if n < 24 or start < 0:
        raise BadSignature("damaged signing block")
    f.seek(start)
    b = f.read(n + 8)
    if struct.unpack_from("<Q", b)[0] != n:
        raise BadSignature("damaged signing block")
    pairs, i, end = {}, 8, len(b) - 24
    while i < end:
        k = struct.unpack_from("<Q", b, i)[0]
        if k < 4 or i + 8 + k > end:
            raise BadSignature("damaged signing block")
        pid = struct.unpack_from("<I", b, i + 8)[0]
        if pid in pairs:
            raise BadSignature("duplicate signing block")
        pairs[pid] = b[i + 12:i + 8 + k]
        i += 8 + k
    return pairs, start, cd, eocd


def content_digest(f, h, start, cd, eocd):
    tops = []
    f.seek(eocd)
    end = bytearray(f.read())
    struct.pack_into("<I", end, 16, start)     # der Endeintrag gilt so, als gäbe es den Signaturblock nicht
    for a, b in ((0, start), (cd, eocd)):
        f.seek(a)
        while a < b:
            c = f.read(min(1 << 20, b - a))
            if not c:
                raise BadSignature("truncated file")
            tops.append(hashlib.new(h, b"\xa5" + struct.pack("<I", len(c)) + c).digest())
            a += len(c)
    tops.append(hashlib.new(h, b"\xa5" + struct.pack("<I", len(end)) + bytes(end)).digest())
    return hashlib.new(h, b"\x5a" + struct.pack("<I", len(tops)) + b"".join(tops)).digest()


def _verify_scheme(f, block, v3, start, cd, eocd):
    certs, digests = [], {}
    signers = _lp(_take(block)[0])
    if not signers:
        raise BadSignature("no signers")
    for s in signers:
        signed, i = _take(s)
        rng = struct.unpack_from("<II", s, i) if v3 else None
        sigs, i = _take(s, i + (8 if v3 else 0))
        pub, _ = _take(s, i)
        ds, j = _take(signed)
        cs, j = _take(signed, j)
        if v3 and struct.unpack_from("<II", signed, j) != rng:
            raise BadSignature("SDK range differs from the signed one")
        # v2 kann sagen, dass die Datei auch v3 trägt: dann ist die v3-Signatur entfernt worden (0xbeeff00d in AOSPs ApkSignatureSchemeV2Verifier)
        if not v3 and any(len(x) >= 8 and struct.unpack_from("<II", x) == (0xBEEFF00D, 3) for x in _lp(_take(signed, j)[0])):
            raise BadSignature("the APK says it has a v3 signature, but that signature is missing")
        ds = [(struct.unpack_from("<I", d)[0], _take(d, 4)[0]) for d in _lp(ds)]
        sigs = [(struct.unpack_from("<I", x)[0], _take(x, 4)[0]) for x in _lp(sigs)]
        if [a for a, _ in ds] != [a for a, _ in sigs]:
            raise BadSignature("digest and signature algorithms differ")
        good = [(a, x) for a, x in sigs if a in ALGS]
        if not good:
            raise BadSignature("unsupported signature algorithm")
        alg, sig = max(good, key=lambda t: ALGS[t[0]][0])
        h, pss = ALGS[alg]
        check_signature(pub, h, sig, signed, pss)
        cert = Cert(_lp(cs)[0])
        if cert.spki != pub:
            raise BadSignature("public key and certificate differ")
        if h not in digests:
            digests[h] = content_digest(f, h, start, cd, eocd)
        if dict(ds)[alg] != digests[h]:
            raise BadSignature("the file was changed after it was signed")
        certs.append(cert)
    return certs


def verify_apk(path):
    """Signatur prüfen wie Android: v3, sonst v2, sonst v1. Liefert (Schema, sortierte Fingerabdrücke)."""
    try:
        with open(path, "rb") as f:
            pairs, start, cd, eocd = signing_block(f)
            for name, key in (("v3", V3), ("v2", V2)):
                if pairs and key in pairs:
                    certs = _verify_scheme(f, pairs[key], name == "v3", start, cd, eocd)
                    return name, sorted(c.sha256 for c in certs)
        with zipfile.ZipFile(path) as z:
            return "v1", sorted(c.sha256 for c in verify_jar(z, weak=True))
    except (struct.error, IndexError, KeyError, ValueError, zipfile.BadZipFile) as e:
        raise BadSignature(f"damaged file ({e})") from e


# ---------------------------------------------------------------- Binär-XML und Ressourcentabelle
def _pool(b, off):
    typ, hdr, size, count, _, flags, strs, _ = struct.unpack_from("<HHIIIIII", b, off)
    if typ != 1:
        raise ValueError("string pool expected")
    out = []
    for k in range(count):
        p = off + strs + struct.unpack_from("<I", b, off + hdr + 4 * k)[0]
        if flags & 0x100:
            p += 2 if b[p] & 0x80 else 1
            n = b[p]
            p += 1
            if n & 0x80:
                n = (n & 0x7F) << 8 | b[p]
                p += 1
            out.append(b[p:p + n].decode("utf-8", "replace"))
        else:
            n = struct.unpack_from("<H", b, p)[0]
            p += 2
            if n & 0x8000:
                n = (n & 0x7FFF) << 16 | struct.unpack_from("<H", b, p)[0]
                p += 2
            out.append(b[p:p + 2 * n].decode("utf-16-le", "replace"))
    return out


def axml(b):
    """[(Tiefe, Element, {Attributname oder Ressourcennummer: Wert})]; Verweise sind ("@", Nummer)."""
    out, i, depth, strs, ids = [], 8, 0, [], []
    while i + 8 <= len(b):
        typ, hdr, size = struct.unpack_from("<HHI", b, i)
        if size < 8:
            break
        if typ == 1:
            strs = _pool(b, i)
        elif typ == 0x180:
            ids = struct.unpack_from(f"<{(size - hdr) // 4}I", b, i + hdr)
        elif typ == 0x102:
            ext = i + hdr
            name = struct.unpack_from("<I", b, ext + 4)[0]
            astart, asize, n = struct.unpack_from("<HHH", b, ext + 8)
            at = {}
            for k in range(n):
                _, an, raw, _, _, t, data = struct.unpack_from("<IIIHBBI", b, ext + astart + k * asize)
                v = strs[data] if t == 3 else strs[raw] if raw != 0xFFFFFFFF else ("@", data) if t in (1, 7) else data
                at[ids[an] if an < len(ids) and ids[an] else strs[an]] = v
            out.append((depth, strs[name], at))
            depth += 1
        elif typ == 0x103:
            depth -= 1
        i += size
    return out


class Arsc:
    def __init__(self, b):
        self.b, self.types = b, {}
        i = struct.unpack_from("<HHI", b)[1]
        self.strs = []
        while i + 8 <= len(b):
            typ, hdr, size = struct.unpack_from("<HHI", b, i)
            if size < 8:
                break
            if typ == 1:
                self.strs = _pool(b, i)
            elif typ == 0x200:
                pkg = struct.unpack_from("<I", b, i + 8)[0]
                j = i + hdr
                while j + 8 <= i + size:
                    t, h, s = struct.unpack_from("<HHI", b, j)
                    if s < 8:
                        break
                    if t == 0x201:
                        self.types.setdefault((pkg, b[j + 8]), []).append(j)
                    j += s
            i += size

    def values(self, rid):
        """[(Sprache, Dichte, Typ, Wert)] einer Ressource in allen Fassungen."""
        b, out, idx = self.b, [], rid & 0xFFFF
        for j in self.types.get((rid >> 24, rid >> 16 & 0xFF), []):
            hdr = struct.unpack_from("<H", b, j + 2)[0]
            flags, count, entries = b[j + 9], *struct.unpack_from("<II", b, j + 12)
            if flags & 1:
                off = next((o * 4 for k, o in struct.iter_unpack("<HH", b[j + hdr:j + hdr + 4 * count]) if k == idx), None)
            elif idx >= count:
                off = None
            elif flags & 2:
                off = struct.unpack_from("<H", b, j + hdr + 2 * idx)[0]
                off = None if off == 0xFFFF else off * 4
            else:
                off = struct.unpack_from("<I", b, j + hdr + 4 * idx)[0]
                off = None if off == 0xFFFFFFFF else off
            if off is None:
                continue
            e = j + entries + off
            size, ef = struct.unpack_from("<HH", b, e)
            if ef & 8:                      # kompakter Eintrag: Typ steckt in den Flags
                t, data = ef >> 8, struct.unpack_from("<I", b, e + 4)[0]
            elif ef & 1:
                continue                    # zusammengesetzt (Stil, Feld)
            else:
                t, data = b[e + size + 3], struct.unpack_from("<I", b, e + size + 4)[0]
            lang = b[j + 20 + 8:j + 20 + 10].strip(b"\0").decode("latin1")
            out.append((lang, struct.unpack_from("<H", b, j + 20 + 14)[0], t, data))
        return out

    def text(self, v, seen=0):
        if isinstance(v, str) or v is None:
            return v
        if not isinstance(v, tuple) or seen > 8:
            return None
        vals = self.values(v[1])
        best = min(vals, key=lambda x: {"": 0, "en": 1}.get(x[0], 2), default=None)
        if not best:
            return None
        return self.strs[best[3]] if best[2] == 3 else self.text(("@", best[3]), seen + 1) if best[2] == 1 else None

    def files(self, v, seen=0):
        """[(Dichte, Datei)] einer Zeichnungsressource."""
        if isinstance(v, str):
            return [(0, v)]
        out = []
        if isinstance(v, tuple) and seen < 8:
            for _, dens, t, data in self.values(v[1]):
                out += [(dens, self.strs[data])] if t == 3 else self.files(("@", data), seen + 1) if t == 1 else []
        return out


LABEL, ICON, NAME, VERCODE, VERNAME, MINSDK, ORIENT = 0x01010001, 0x01010002, 0x01010003, 0x0101021B, 0x0101021C, 0x0101020C, 0x0101001E
DRAWABLE, ROUND = 0x01010199, 0x0101052C
LANDSCAPE = {0, 6, 8, 11}


def _icon(z, arsc, v, names, seen=0):
    """Größtes PNG eines Symbols; bei "adaptiven" Symbolen das des Vordergrunds."""
    files = sorted((x for x in arsc.files(v) if x[1] in names), key=lambda x: x[0] if x[0] < 0xFFF0 else 0, reverse=True)
    for dens, n in files:
        if n.lower().endswith(".png") and not n.lower().endswith(".9.png"):
            return z.read(n)
    if seen < 3:
        for _, n in files:
            if n.lower().endswith(".xml"):
                els = axml(z.read(n))
                for want in ("foreground", "monochrome", "bitmap", "layer-list", "item"):
                    for _, el, at in els:
                        if el == want:
                            r = _icon(z, arsc, at.get(DRAWABLE) or at.get(0x01010119), names, seen + 1)
                            if r:
                                return r
    return None


def read_apk(path):
    """Angaben aus Manifest und Ressourcen. Wirft ValueError, wenn die Datei kein APK ist."""
    try:
        with zipfile.ZipFile(path) as z:
            names = set(z.namelist())
            if "AndroidManifest.xml" not in names:
                raise ValueError("no AndroidManifest.xml in it")
            els = axml(z.read("AndroidManifest.xml"))
            try:
                arsc = Arsc(z.read("resources.arsc"))
            except KeyError:
                arsc = Arsc(struct.pack("<HHI", 2, 12, 12) + b"\0" * 4)
            man = next(at for _, n, at in els if n == "manifest")
            app = next((at for _, n, at in els if n == "application"), {})
            sdk = next((at for _, n, at in els if n == "uses-sdk"), {})
            info = {"package": man.get("package"), "version_code": man.get(VERCODE) or 0, "version": str(arsc.text(man.get(VERNAME)) or ""),
                    "min_sdk": sdk.get(MINSDK) if isinstance(sdk.get(MINSDK), int) else 1, "label": arsc.text(app.get(LABEL)),
                    "abis": sorted({n.split("/")[1] for n in names if re.fullmatch(r"lib/[^/]+/[^/]+\.so", n)}), "landscape": False, "launchable": False}
            if not isinstance(info["package"], str) or not re.fullmatch(r"[A-Za-z][A-Za-z0-9_]*(\.[A-Za-z][A-Za-z0-9_]*)+", info["package"]):
                raise ValueError("no valid package name")
            # die Aktivität mit dem Eintrag für den Startbildschirm bestimmt Ausrichtung und notfalls Name und Symbol
            act = {}
            for _, n, at in els:
                if n in ("activity", "activity-alias"):
                    act = at
                elif n == "category" and at.get(NAME) == "android.intent.category.LAUNCHER":
                    info["launchable"] = True
                    info["landscape"] = act.get(ORIENT) in LANDSCAPE
                    info["label"] = info["label"] or arsc.text(act.get(LABEL))
                    app.setdefault(ICON, act.get(ICON))
                    break
            info["label"] = (info["label"] or info["package"]).strip()
            try:
                info["icon"] = _icon(z, arsc, app.get(ICON), names)
            except (struct.error, IndexError, KeyError, ValueError):
                info["icon"] = None
            return info
    except (struct.error, IndexError, StopIteration, zipfile.BadZipFile) as e:
        raise ValueError(f"damaged file ({e or type(e).__name__})") from e
