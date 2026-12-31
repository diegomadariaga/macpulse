#!/usr/bin/env swift
import CryptoKit
import Foundation

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("Error: \(message)\n".utf8))
    exit(1)
}

func usage() -> Never {
    let text = """
        Uso:
          ed25519_sign.swift keygen
          ed25519_sign.swift sign <archivo> <salida.sig>
          ed25519_sign.swift verify <archivo> <firma.sig> [clave_publica_base64]

        Variables de entorno:
          ED25519_PRIVATE_KEY        Clave privada Ed25519 en Base64 (requerida para 'sign')
          UPDATE_SIGNING_PUBLIC_KEY  Clave pública Ed25519 en Base64 (opcional para 'verify')
        """
    FileHandle.standardError.write(Data((text + "\n").utf8))
    exit(1)
}

let args = Array(CommandLine.arguments.dropFirst())
guard let command = args.first else {
    usage()
}

switch command {
case "keygen":
    let privateKey = Curve25519.Signing.PrivateKey()
    let publicKey = privateKey.publicKey
    print("ED25519_PRIVATE_KEY=\(privateKey.rawRepresentation.base64EncodedString())")
    print("UPDATE_SIGNING_PUBLIC_KEY=\(publicKey.rawRepresentation.base64EncodedString())")

case "sign":
    guard args.count == 3 else { usage() }
    let filePath = args[1]
    let outputPath = args[2]

    guard
        let rawPrivBase64 = ProcessInfo.processInfo.environment["ED25519_PRIVATE_KEY"]?
            .trimmingCharacters(in: .whitespacesAndNewlines),
        !rawPrivBase64.isEmpty,
        let privData = Data(base64Encoded: rawPrivBase64),
        let privateKey = try? Curve25519.Signing.PrivateKey(rawRepresentation: privData)
    else {
        fail("ED25519_PRIVATE_KEY no está definida o no es una clave Ed25519 Base64 válida.")
    }

    let fileURL = URL(fileURLWithPath: filePath)
    let payload: Data
    do {
        payload = try Data(contentsOf: fileURL, options: .mappedIfSafe)
    } catch {
        fail("No se pudo leer '\(filePath)': \(error.localizedDescription)")
    }

    let signature: Data
    do {
        signature = try privateKey.signature(for: payload)
    } catch {
        fail("No se pudo firmar '\(filePath)': \(error.localizedDescription)")
    }

    let outputURL = URL(fileURLWithPath: outputPath)
    do {
        try Data((signature.base64EncodedString() + "\n").utf8).write(to: outputURL, options: .atomic)
    } catch {
        fail("No se pudo escribir firma en '\(outputPath)': \(error.localizedDescription)")
    }

case "verify":
    guard args.count == 3 || args.count == 4 else { usage() }
    let filePath = args[1]
    let sigPath = args[2]
    let pubKeyRaw: String?
    if args.count == 4 {
        pubKeyRaw = args[3]
    } else {
        pubKeyRaw = ProcessInfo.processInfo.environment["UPDATE_SIGNING_PUBLIC_KEY"]
    }

    guard let pubBase64 = pubKeyRaw?.trimmingCharacters(in: .whitespacesAndNewlines),
        !pubBase64.isEmpty,
        let pubData = Data(base64Encoded: pubBase64),
        let publicKey = try? Curve25519.Signing.PublicKey(rawRepresentation: pubData)
    else {
        fail("Falta una clave pública Ed25519 válida (argumento o UPDATE_SIGNING_PUBLIC_KEY).")
    }

    let payload: Data
    let sigFileData: Data
    do {
        payload = try Data(contentsOf: URL(fileURLWithPath: filePath), options: .mappedIfSafe)
        sigFileData = try Data(contentsOf: URL(fileURLWithPath: sigPath))
    } catch {
        fail("No se pudo leer archivo o firma: \(error.localizedDescription)")
    }

    let rawSig: Data
    if sigFileData.count == 64 {
        rawSig = sigFileData
    } else if let text = String(data: sigFileData, encoding: .utf8),
        let token = text.trimmingCharacters(in: .whitespacesAndNewlines)
            .split(whereSeparator: { $0.isWhitespace })
            .first
            .map(String.init),
        let decoded = Data(base64Encoded: token),
        decoded.count == 64
    {
        rawSig = decoded
    } else {
        fail("Formato de firma inválido en '\(sigPath)'.")
    }

    guard publicKey.isValidSignature(rawSig, for: payload) else {
        fail("Firma Ed25519 INVÁLIDA para '\(filePath)'.")
    }
    print("OK")

default:
    usage()
}
