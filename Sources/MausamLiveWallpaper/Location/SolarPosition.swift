import Foundation

/// Low-precision sun position, about 0.5° accuracy (docs/data-model.md, Solar position).
enum SolarPosition {
    struct Angles: Equatable, Sendable {
        var elevation: Double   // degrees above the horizon
        var azimuth: Double     // degrees clockwise from north, [0, 360)
    }

    static func angles(at date: Date, coordinate: Coordinate) -> Angles {
        let rad = Double.pi / 180
        let jd = date.timeIntervalSince1970 / 86_400 + 2_440_587.5   // Julian date
        let n = jd - 2_451_545.0                                     // days since J2000
        let meanLongitude = norm360(280.460 + 0.9856474 * n)
        let meanAnomaly = norm360(357.528 + 0.9856003 * n)
        let eclipticLongitude = meanLongitude + 1.915 * sin(meanAnomaly * rad) + 0.020 * sin(2 * meanAnomaly * rad)
        let obliquity = 23.439 - 0.0000004 * n
        let rightAscension = atan2(cos(obliquity * rad) * sin(eclipticLongitude * rad), cos(eclipticLongitude * rad)) / rad
        let declination = asin(sin(obliquity * rad) * sin(eclipticLongitude * rad))
        let gmst = norm360(280.46061837 + 360.98564736629 * n)
        let hourAngle = norm180(gmst + coordinate.longitude - rightAscension) * rad
        let latitude = coordinate.latitude * rad

        let elevation = asin(sin(latitude) * sin(declination) + cos(latitude) * cos(declination) * cos(hourAngle))
        let azimuth = atan2(-sin(hourAngle), tan(declination) * cos(latitude) - sin(latitude) * cos(hourAngle))
        return Angles(elevation: elevation / rad, azimuth: norm360(azimuth / rad))
    }

    static func norm360(_ a: Double) -> Double {
        a - 360 * (a / 360).rounded(.down)
    }

    static func norm180(_ a: Double) -> Double {
        RegionMath.wrap180(a)
    }
}
