// De AnisetteKit, solo lo que nombra SideSign al entrar en la cuenta.

public enum AnisetteKitLogging { public static func setLogging(_ x: Bool) {} }

public struct AnisetteRequestHeaders
{
    public var (machineID, oneTimePassword, localUserID, routingInfo, deviceID, serialNumber, clientInfo, userAgent, clientTime, locale, timeZone) = ("", "", "", "", "", "", "", "", "", "", "")
    public init() {}
    public func with(_ b: (inout Self) -> Void) -> Self { var x = self; b(&x); return x }
}
