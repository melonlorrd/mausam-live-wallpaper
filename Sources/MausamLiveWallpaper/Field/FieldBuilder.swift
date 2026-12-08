/// Forecast arrays to texture layout (docs/weather-data.md, Field builder). Pure.
enum FieldBuilder {
    /// One forecast hour as interleaved (u, v) and (low, mid, high, precipitation), [row][column].
    static func hour(_ index: Int, of forecast: FieldForecast) -> (wind: [Float], cloud: [Float]) {
        let count = forecast.grid.points.count
        let start = index * count
        var wind = [Float](repeating: 0, count: count * 2)
        var cloud = [Float](repeating: 0, count: count * 4)
        for point in 0..<count {
            let i = start + point
            wind[point * 2] = forecast.windU[i]
            wind[point * 2 + 1] = forecast.windV[i]
            cloud[point * 4] = forecast.cloudLow[i]
            cloud[point * 4 + 1] = forecast.cloudMid[i]
            cloud[point * 4 + 2] = forecast.cloudHigh[i]
            cloud[point * 4 + 3] = forecast.precipitation[i]
        }
        return (wind, cloud)
    }
}
