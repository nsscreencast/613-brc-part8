import Foundation
import Darwin

struct Entry {
    var min: Int
    var max: Int
    var sum: Int64
    var count: Int

    var mean: Double {
        Double(sum) / Double(count) / 10
    }

    init(min: Int = .max, max: Int = .min, sum: Int64 = 0, count: Int = 0) {
        self.min = min
        self.max = max
        self.sum = sum
        self.count = count
    }
}

extension Entry: CustomStringConvertible {
    var description: String {
        let min = Float(self.min) / 10
        let max = Float(self.max) / 10
        return String(format: "%.1f/%.1f/%.1f", min, max, mean)
    }
}

typealias Results = [CityKey: Entry]

struct CityKey: Hashable, @unchecked Sendable {
    // only safe while the mmap is alive
    let ptr: UnsafePointer<UInt8>
    let count: Int
    let precomputedHash: UInt64

    func hash(into hasher: inout Hasher) {
        hasher.combine(precomputedHash)
    }

    static func ==(lhs: CityKey, rhs: CityKey) -> Bool {
        lhs.count == rhs.count &&
            memcmp(lhs.ptr, rhs.ptr, lhs.count) == 0
    }
}

struct CityName: CustomStringConvertible {
    init(cityKey: CityKey) {
        cityName = String(decoding: UnsafeBufferPointer(start: cityKey.ptr, count: cityKey.count), as: UTF8.self)
    }

    let cityName: String

    var description: String { cityName }
}

struct MappedFile: @unchecked Sendable {
    let base: UnsafeRawPointer
    let size: Int
    
    var bytes: UnsafePointer<UInt8> {
        base.assumingMemoryBound(to: UInt8.self)
    }
}

@main
struct _brc {
    static func main() async throws {
        let path = getenv("INPUT_FILE").flatMap { String(cString: $0) } ?? "measurements.txt"
        precondition(FileManager.default.fileExists(atPath: path))

        let attrs = try FileManager.default.attributesOfItem(atPath: path)
        let size = Int(attrs[.size] as! Int64)

        let fd = open(path, O_RDONLY)
        let ptr = mmap(nil, size, PROT_READ, MAP_PRIVATE, fd, 0)!
//        madvise(ptr, size, MADV_SEQUENTIAL)
        defer {
            munmap(ptr, size)
            close(fd)
        }
        
        let file = MappedFile(base: ptr, size: size)

        let formatter = ByteCountFormatter()
        print("File is: \(formatter.string(fromByteCount: Int64(size)))")
        
        let cores = ProcessInfo.processInfo.processorCount * 2
        let ranges = chunkRanges(in: file, count: cores)

        let results = await withTaskGroup(of: Results.self, returning: Results.self) { group in
            for range in ranges {
                group.addTask {
                    processResults(in: file, range: range)
                }
            }
                
            var merged = Results()
            for await chunkResults in group {
                merged.merge(chunkResults, uniquingKeysWith: { a, b in
                        Entry(
                            min: min(a.min, b.min),
                            max: max(a.max, b.max),
                            sum: a.sum + b.sum,
                            count: a.count + b.count
                        )
                })
            }
            return merged
        }
        

        let lines = results.map { key, value in
            "\(CityName(cityKey: key))=\(value)"
        }

        for line in lines.sorted() {
            print(line)
        }
    }
    
    static func chunkRanges(in file: MappedFile, count: Int) -> [Range<Int>] {
        let targetSize: Int = file.size / count
        var ranges: [Range<Int>] = []
        
        var start = 0
        for i in 1...count {
            var end = min(i * targetSize, file.size)
            if i == count {
                end = file.size
            } else {
                // search ahead until we find a newline
                let newline = memchr(file.base + end, Int32(UInt8.newLineByte), file.size - end)!
                end = file.base.distance(to: newline) + 1
            }
            
            ranges.append(start..<end)
            start = end
        }
        
        return ranges
    }

    static func processResults(in file: MappedFile, range: Range<Int>) -> Results {
        let base = (file.base + range.lowerBound).assumingMemoryBound(to: UInt8.self)
        let count = range.upperBound - range.lowerBound
        let buffer = UnsafeBufferPointer(start: base, count: count)
        var pos = 0
        var results = Results()
        while true {
            guard let semiPointer = memchr(base + pos, Int32(UInt8.semicolon), count - pos) else { return results }
            guard let newlinePointer = memchr(base + pos, Int32(UInt8.newLineByte), count - pos) else { return results }

            let cityStart = pos
            let rawptr = UnsafeMutableRawPointer(mutating: base)
            let cityLength = abs(semiPointer.distance(to: rawptr.advanced(by: pos)))

            let cityKey = CityKey(
                ptr: base.advanced(by: cityStart),
                count: cityLength,
                precomputedHash: fnvHash(base + cityStart, count: cityLength)
            )

            pos += cityLength + 1

            let newlineIndex = abs(newlinePointer.distance(to: rawptr))
            let temperatureBytes = buffer[pos..<newlineIndex]
            pos = newlineIndex + 1

            // 16.2 -> 162 / 10
            // Float(String(decoding: temperatureBytes, as: UTF8.self))!
            let temperature: Int = parseTemperature(temperatureBytes)
            var entry = results[cityKey] ?? Entry()
            entry.count += 1
            entry.min = min(entry.min, temperature)
            entry.max = max(entry.max, temperature)
            entry.sum += Int64(temperature)
            results[cityKey] = entry
        }
        
        return results
    }

    @inline(__always)
    static func parseTemperature(_ slice: Slice<UnsafeBufferPointer<UInt8>>) -> Int {
        // 1.0
        // -1.0
        // 12.5
        // -12.5
        var value = 0
        var pos = slice.startIndex
        let isNegative = slice[pos] == .minus
        if isNegative {
            pos = slice.index(after: pos)
        }
        let zeroHex: UInt8 = 0x30
        while pos < slice.endIndex {
            defer { pos = slice.index(after: pos) }
            let char = slice[pos]
            if char == .period {
                continue
            }

            let digit = char &- zeroHex
            value &*= 10
            value &+= Int(digit)
        }

        return isNegative ? -value : value
    }

   
    static func findNext(byte: UInt8, in buffer: UnsafeBufferPointer<UInt8>, from position: Int) -> Int? {
        // if x == y
        // if x + 0 == y
        // if x + 1 == y
        // if x + 2 == y
        // if x + 3 == y
        // [0, 1, 0, 0]
        for index in position..<buffer.count {
            if buffer[index] == byte {
                return index
            }
        }

        return nil
    }
}

extension UInt8 {
    static let newLineByte: UInt8 = 0x0a
    static let semicolon: UInt8 = 0x3b
    static let minus: UInt8 = 0x2d
    static let period: UInt8 = 0x2e
}

/// sdbm hash of the string contents
///
/// As defined by http://www.cse.yorku.ca/~oz/hash.html
func sdbmHash(_ slice: any Sequence<UInt8>) -> UInt64 {
    var hash: UInt64 = 0

    for c in slice {
        // opt into overflow with ampersand-prefixed operators
        hash = UInt64(c) &+ (hash << 6) &+ (hash << 16) &- hash
    }

    return hash
}

// https://en.wikipedia.org/wiki/Fowler–Noll–Vo_hash_function
func fnvHash(_ pointer: UnsafePointer<UInt8>, count: Int) -> UInt64 {
    let FNVPrime: UInt64 = 1099511628211
    let FNVOffsetBasis: UInt64 = 14695981039346656037

    var hash: UInt64 = FNVOffsetBasis

    for i in 0..<count {
        hash = (hash ^ UInt64(pointer[i])) &* FNVPrime
    }

    return hash
}
