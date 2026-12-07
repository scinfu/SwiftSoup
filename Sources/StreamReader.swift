//
//  StreamReader.swift
//  SwifSoup
//
//  Created by Nabil Chatbi on 08/10/16.
//

import Foundation

class StreamReader {

    let encoding: String.Encoding
    let chunkSize: Int
    var fileHandle: FileHandle!
    let delimData: Data
    var buffer: Data
    var readOffset: Int
    var searchOffset: Int
    var atEof: Bool

    init?(path: String, delimiter: String = "\n", encoding: String.Encoding = .utf8,
          chunkSize: Int = 4096) {

        guard let fileHandle = FileHandle(forReadingAtPath: path),
            let delimData = delimiter.data(using: encoding) else {
                return nil
        }
        self.encoding = encoding
        self.chunkSize = chunkSize
        self.fileHandle = fileHandle
        self.delimData = delimData
        self.buffer = Data(capacity: chunkSize)
        self.readOffset = 0
        self.searchOffset = 0
        self.atEof = false
    }

    deinit {
        self.close()
    }

    /// Return next line, or nil on EOF.
    func nextLine() -> String? {
        precondition(fileHandle != nil, "Attempt to read from closed file")

        // Read data chunks from file until a line delimiter is found:
        while !atEof {
            let searchStart = Swift.max(readOffset, searchOffset)
            if searchStart < buffer.count,
               let range = buffer.range(of: delimData, options: [], in: searchStart..<buffer.count) {
                // Convert complete line (excluding the delimiter) to a string:
                let line = String(data: buffer.subdata(in: readOffset..<range.lowerBound), encoding: encoding)
                readOffset = range.upperBound
                searchOffset = readOffset
                // Compact only when at least half of the buffer has been consumed (amortized O(1)).
                if readOffset == buffer.count {
                    buffer.removeAll(keepingCapacity: true)
                    readOffset = 0
                    searchOffset = 0
                } else if readOffset >= chunkSize && readOffset * 2 >= buffer.count {
                    buffer.removeSubrange(0..<readOffset)
                    readOffset = 0
                    searchOffset = 0
                }
                return line
            }
            let prevEnd = buffer.count
            let tmpData = fileHandle.readData(ofLength: chunkSize)
            if tmpData.count > 0 {
                buffer.append(tmpData)
                searchOffset = Swift.max(readOffset, prevEnd - Swift.max(0, delimData.count - 1))
            } else {
                // EOF or read error.
                atEof = true
                if readOffset < buffer.count {
                    // Buffer contains last line in file (not terminated by delimiter).
                    let line = String(data: buffer.subdata(in: readOffset..<buffer.count), encoding: encoding)
                    buffer.removeAll(keepingCapacity: false)
                    readOffset = 0
                    searchOffset = 0
                    return line
                }
            }
        }
        return nil
    }

    /// Start reading from the beginning of file.
    func rewind() {
        fileHandle.seek(toFileOffset: 0)
        buffer.removeAll(keepingCapacity: true)
        readOffset = 0
        searchOffset = 0
        atEof = false
    }

    /// Close the underlying file. No reading must be done after calling this method.
    func close() {
        fileHandle?.closeFile()
        fileHandle = nil
    }
}

extension StreamReader: Sequence {
    func makeIterator() -> AnyIterator<String> {
        return AnyIterator {
            return self.nextLine()
        }
    }
}
