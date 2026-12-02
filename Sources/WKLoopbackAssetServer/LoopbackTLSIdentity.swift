//
//  LoopbackTLSIdentity.swift
//  WKLoopbackAssetServer
//
//  Created by Sun on 2026/12/2.
//

import Foundation
import Network
import Security

/// 本机 Loopback TLS 身份与精确证书 Pinning 校验器。
///
/// 作用：让 `NWListener` 以 `https://127.0.0.1:<port>` 提供服务，彻底通过 WebKit 在真实 `https://`
/// 页面下的 Mixed Content 校验；同时在 `WKNavigationDelegate` 中仅对 `127.0.0.1`/`localhost`
/// 且叶证书 DER 字节与本机证书完全一致的连接放行，绝不放行任何外部域名的自签证书。
public final class LoopbackTLSIdentity: @unchecked Sendable {
    public let identity: SecIdentity
    public let certificateDER: Data

    public init(p12Data: Data, passphrase: String) throws {
        var items: CFArray?
        let options: [String: Any] = [kSecImportExportPassphrase as String: passphrase]
        let status = SecPKCS12Import(p12Data as CFData, options as CFDictionary, &items)
        guard status == errSecSuccess,
              let dictArray = items as? [[String: Any]],
              let first = dictArray.first,
              let secIdentity = first[kSecImportItemIdentity as String] else {
            throw NSError(
                domain: "LoopbackTLSIdentity",
                code: Int(status),
                userInfo: [NSLocalizedDescriptionKey: "导入 Loopback PKCS#12 证书失败 (OSStatus=\(status))"]
            )
        }

        // swiftlint:disable:next force_cast
        let typedIdentity = secIdentity as! SecIdentity
        var certRef: SecCertificate?
        let copyStatus = SecIdentityCopyCertificate(typedIdentity, &certRef)
        guard copyStatus == errSecSuccess, let certRef else {
            throw NSError(
                domain: "LoopbackTLSIdentity",
                code: Int(copyStatus),
                userInfo: [NSLocalizedDescriptionKey: "提取 Loopback 证书失败 (OSStatus=\(copyStatus))"]
            )
        }

        self.identity = typedIdentity
        self.certificateDER = SecCertificateCopyData(certRef) as Data
    }

    /// 加载随 `WKLoopbackAssetServer` 打包的 `127.0.0.1` 自签证书。
    public static func bundled() throws -> LoopbackTLSIdentity {
        guard let url = Bundle.module.url(forResource: "loopback-localhost", withExtension: "p12") else {
            throw NSError(
                domain: "LoopbackTLSIdentity",
                code: -1,
                userInfo: [NSLocalizedDescriptionKey: "未找到内置 loopback-localhost.p12 证书"]
            )
        }
        let data = try Data(contentsOf: url)
        return try LoopbackTLSIdentity(p12Data: data, passphrase: "loopback-local-tls")
    }

    /// 构造供 `NWListener` 使用的 TLS `NWParameters`。
    public func makeTLSParameters() -> NWParameters {
        let tlsOptions = NWProtocolTLS.Options()
        if let secIdentity = sec_identity_create(identity) {
            sec_protocol_options_set_local_identity(tlsOptions.securityProtocolOptions, secIdentity)
        }
        sec_protocol_options_set_min_tls_protocol_version(tlsOptions.securityProtocolOptions, .TLSv12)

        let tcpOptions = NWProtocolTCP.Options()
        let parameters = NWParameters(tls: tlsOptions, tcp: tcpOptions)
        parameters.allowLocalEndpointReuse = true
        return parameters
    }

    /// 供 `WKNavigationDelegate.webView(_:didReceive:completionHandler:)` 调用：
    /// 仅当 host 为 `127.0.0.1` / `localhost` 且叶证书与本机证书完全一致时返回信任凭证。
    public func credential(for challenge: URLAuthenticationChallenge) -> URLCredential? {
        let space = challenge.protectionSpace
        guard space.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              space.host == "127.0.0.1" || space.host == "localhost",
              let trust = space.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let leaf = chain.first else {
            return nil
        }

        let leafDER = SecCertificateCopyData(leaf) as Data
        guard leafDER == certificateDER else {
            return nil
        }
        return URLCredential(trust: trust)
    }
}
