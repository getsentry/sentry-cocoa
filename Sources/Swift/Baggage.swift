import Foundation

/// Dynamic sampling context sent in the `baggage` HTTP header.
@objc(SentryBaggage)
public class Baggage: NSObject {
    private var traceIdValue: SentryId?
    private var publicKeyValue: String?

    /// HTTP header field that carries baggage.
    public static let httpHeaderField = "baggage"

    /// Trace ID.
    @objc public var traceId: SentryId {
        traceIdValue ?? .empty
    }

    /// Public key from the DSN used by the SDK.
    @objc public var publicKey: String {
        publicKeyValue ?? ""
    }

    /// The release name as specified in client options.
    @objc public private(set) var releaseName: String?

    /// The environment name as specified in client options.
    @objc public private(set) var environment: String?

    /// The transaction name set on the scope.
    @objc public private(set) var transaction: String?

    /// The id attribute of the user context.
    @objc public var userId: String? {
        nil
    }

    /// The random value used to determine if the trace is sampled.
    @objc public private(set) var sampleRand: String?

    /// The sample rate.
    @objc public private(set) var sampleRate: String?

    /// Value indicating whether the trace was sampled.
    @objc public var sampled: String?

    /// The replay ID.
    @objc public var replayId: String?

    /// The organization ID extracted from the DSN or configured explicitly.
    @objc public private(set) var orgId: String?

    @objc public override init() {
        super.init()
    }

    /// Creates baggage without a sample random value or organization ID.
    @objc(initWithTraceId:publicKey:releaseName:environment:transaction:sampleRate:sampled:replayId:)
    public init(
        trace: SentryId,
        publicKey: String,
        releaseName: String?,
        environment: String?,
        transaction: String?,
        sampleRate: String?,
        sampled: String?,
        replayId: String?
    ) {
        super.init()
        setValues(
            trace: trace,
            publicKey: publicKey,
            releaseName: releaseName,
            environment: environment,
            transaction: transaction,
            sampleRate: sampleRate,
            sampleRand: nil,
            sampled: sampled,
            replayId: replayId,
            orgId: nil
        )
    }

    /// Creates baggage without an organization ID.
    @objc(initWithTraceId:publicKey:releaseName:environment:transaction:sampleRate:sampleRand:sampled:replayId:)
    public init(
        trace: SentryId,
        publicKey: String,
        releaseName: String?,
        environment: String?,
        transaction: String?,
        sampleRate: String?,
        sampleRand: String?,
        sampled: String?,
        replayId: String?
    ) {
        super.init()
        setValues(
            trace: trace,
            publicKey: publicKey,
            releaseName: releaseName,
            environment: environment,
            transaction: transaction,
            sampleRate: sampleRate,
            sampleRand: sampleRand,
            sampled: sampled,
            replayId: replayId,
            orgId: nil
        )
    }

    /// Creates baggage with all dynamic sampling context fields.
    @objc(initWithTraceId:publicKey:releaseName:environment:transaction:sampleRate:sampleRand:sampled:replayId:orgId:)
    public init(
        trace: SentryId,
        publicKey: String,
        releaseName: String?,
        environment: String?,
        transaction: String?,
        sampleRate: String?,
        sampleRand: String?,
        sampled: String?,
        replayId: String?,
        orgId: String?
    ) {
        super.init()
        setValues(
            trace: trace,
            publicKey: publicKey,
            releaseName: releaseName,
            environment: environment,
            transaction: transaction,
            sampleRate: sampleRate,
            sampleRand: sampleRand,
            sampled: sampled,
            replayId: replayId,
            orgId: orgId
        )
    }

    private func setValues(
        trace: SentryId,
        publicKey: String,
        releaseName: String?,
        environment: String?,
        transaction: String?,
        sampleRate: String?,
        sampleRand: String?,
        sampled: String?,
        replayId: String?,
        orgId: String?
    ) {
        traceIdValue = trace
        publicKeyValue = publicKey
        self.releaseName = releaseName
        self.environment = environment
        self.transaction = transaction
        self.sampleRate = sampleRate
        self.sampleRand = sampleRand
        self.sampled = sampled
        self.replayId = replayId
        self.orgId = orgId
    }

    /// Returns the value to use in a request header.
    @discardableResult
    @objc(toHTTPHeaderWithOriginalBaggage:)
    public func toHTTPHeader(withOriginalBaggage originalBaggage: [AnyHashable: Any]?) -> String {
        var information: [String: String] = [:]
        originalBaggage?.forEach { key, value in
            if let key = key as? String, let value = value as? String {
                information[key] = value
            }
        }

        if let traceIdValue {
            information["sentry-trace_id"] = traceIdValue.sentryIdString
        } else {
            information.removeValue(forKey: "sentry-trace_id")
        }
        if let publicKeyValue {
            information["sentry-public_key"] = publicKeyValue
        } else {
            information.removeValue(forKey: "sentry-public_key")
        }
        overwrite(releaseName, forKey: "sentry-release", in: &information)
        overwrite(environment, forKey: "sentry-environment", in: &information)
        overwrite(transaction, forKey: "sentry-transaction", in: &information)
        overwrite(sampleRand, forKey: "sentry-sample_rand", in: &information)
        overwrite(sampleRate, forKey: "sentry-sample_rate", in: &information)
        overwrite(sampled, forKey: "sentry-sampled", in: &information)
        overwrite(replayId, forKey: "sentry-replay_id", in: &information)
        overwrite(orgId, forKey: "sentry-org_id", in: &information)

        return SentryBaggageSerialization.encodeDictionary(information)
    }

    private func overwrite(_ value: String?, forKey key: String, in information: inout [String: String]) {
        guard let value else {
            return
        }
        information[key] = value
    }
}
