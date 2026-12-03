import Foundation
import zlib

struct FinancialReportWorkbook {
    enum Cell {
        case text(String)
        case integer(Int)
        case amount(Double)
        case date(Date)
        case dateTime(Date)
        case blank
    }

    struct Sheet {
        let name: String
        let headers: [String]
        let widths: [Int]
        let rows: [[Cell]]
    }

    let sheets: [Sheet]

    private static let spreadsheetNS = "http://schemas.openxmlformats.org/spreadsheetml/2006/main"
    private static let documentRels = "http://schemas.openxmlformats.org/officeDocument/2006/relationships"
    private static let packageRels = "http://schemas.openxmlformats.org/package/2006/relationships"
    private static let contentTypes = "application/vnd.openxmlformats-officedocument.spreadsheetml"

    func write(to url: URL) throws {
        var zip = WorkbookZip()
        var sheetReferences = ""
        var sheetRelationships = ""
        var sheetTypes = ""
        for (index, sheet) in sheets.enumerated() {
            guard sheet.rows.count < 1_048_576 else { throw WorkbookExportError.sizeLimit }
            let id = index + 1
            let path = "worksheets/sheet\(id).xml"
            try zip.add("xl/\(path)", xml: worksheetXML(sheet))
            sheetReferences += "<sheet name=\"\(Self.xmlText(sheet.name))\" sheetId=\"\(id)\" r:id=\"rId\(id)\"/>"
            sheetRelationships += relationship("rId\(id)", type: "worksheet", target: path)
            sheetTypes += "<Override PartName=\"/xl/\(path)\" ContentType=\"\(Self.contentTypes).worksheet+xml\"/>"
        }

        try zip.add("xl/workbook.xml", xml: """
        <workbook xmlns="\(Self.spreadsheetNS)" xmlns:r="\(Self.documentRels)">
          <bookViews><workbookView/></bookViews>
          <sheets>\(sheetReferences)</sheets>
        </workbook>
        """)
        try zip.add("_rels/.rels", xml: """
        <Relationships xmlns="\(Self.packageRels)">
          \(relationship("rId1", type: "officeDocument", target: "xl/workbook.xml"))
        </Relationships>
        """)
        try zip.add("xl/_rels/workbook.xml.rels", xml: """
        <Relationships xmlns="\(Self.packageRels)">
          \(sheetRelationships)
          \(relationship("rId\(sheets.count + 1)", type: "styles", target: "styles.xml"))
        </Relationships>
        """)
        try zip.add("[Content_Types].xml", xml: """
        <Types xmlns="http://schemas.openxmlformats.org/package/2006/content-types">
          <Default Extension="rels" ContentType="application/vnd.openxmlformats-package.relationships+xml"/>
          <Default Extension="xml" ContentType="application/xml"/>
          <Override PartName="/xl/workbook.xml" ContentType="\(Self.contentTypes).sheet.main+xml"/>
          <Override PartName="/xl/styles.xml" ContentType="\(Self.contentTypes).styles+xml"/>
          \(sheetTypes)
        </Types>
        """)
        try zip.add("xl/styles.xml", xml: """
        <styleSheet xmlns="\(Self.spreadsheetNS)">
          <numFmts count="2">
            <numFmt numFmtId="164" formatCode="dd/mm/yyyy"/>
            <numFmt numFmtId="165" formatCode="dd/mm/yyyy hh:mm"/>
          </numFmts>
          <fonts count="2">
            <font><sz val="11"/><name val="Calibri"/></font>
            <font><b/><sz val="11"/><color rgb="FFFFFFFF"/><name val="Calibri"/></font>
          </fonts>
          <fills count="3">
            <fill><patternFill patternType="none"/></fill>
            <fill><patternFill patternType="gray125"/></fill>
            <fill><patternFill patternType="solid"><fgColor rgb="FF18645F"/><bgColor indexed="64"/></patternFill></fill>
          </fills>
          <borders count="1"><border><left/><right/><top/><bottom/><diagonal/></border></borders>
          <cellStyleXfs count="1"><xf numFmtId="0" fontId="0" fillId="0" borderId="0"/></cellStyleXfs>
          <cellXfs count="5">
            <xf numFmtId="0" fontId="0" fillId="0" borderId="0" xfId="0"/>
            <xf numFmtId="0" fontId="1" fillId="2" borderId="0" xfId="0" applyFont="1" applyFill="1"/>
            <xf numFmtId="164" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
            <xf numFmtId="165" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
            <xf numFmtId="3" fontId="0" fillId="0" borderId="0" xfId="0" applyNumberFormat="1"/>
          </cellXfs>
          <cellStyles count="1"><cellStyle name="Normal" xfId="0" builtinId="0"/></cellStyles>
        </styleSheet>
        """)
        try zip.finish().write(to: url, options: .atomic)
    }

    private func relationship(_ id: String, type: String, target: String) -> String {
        "<Relationship Id=\"\(id)\" Type=\"\(Self.documentRels)/\(type)\" Target=\"\(target)\"/>"
    }

    private func worksheetXML(_ sheet: Sheet) -> String {
        let columns = sheet.widths.enumerated().map { index, width in
            "<col min=\"\(index + 1)\" max=\"\(index + 1)\" width=\"\(width)\" customWidth=\"1\"/>"
        }.joined()
        var xml = """
        <worksheet xmlns="\(Self.spreadsheetNS)">
        <sheetViews><sheetView workbookViewId="0"><pane ySplit="1" topLeftCell="A2" activePane="bottomLeft" state="frozen"/></sheetView></sheetViews>
        <cols>\(columns)</cols><sheetData>
        """
        let columnNames = sheet.headers.indices.map { String(UnicodeScalar(65 + $0)!) }
        xml += "<row r=\"1\">"
        for (column, header) in zip(columnNames, sheet.headers) {
            xml += cellXML(.text(header), reference: "\(column)1", style: 1)
        }
        xml += "</row>"
        for (index, row) in sheet.rows.enumerated() {
            let rowNumber = index + 2
            xml += "<row r=\"\(rowNumber)\">"
            for (column, cell) in zip(columnNames, row) {
                xml += cellXML(cell, reference: "\(column)\(rowNumber)")
            }
            xml += "</row>"
        }
        return xml + "</sheetData></worksheet>"
    }

    private func cellXML(_ cell: Cell, reference: String, style: Int = 0) -> String {
        switch cell {
        case .text(let value):
            let escaped = Self.xmlText(value)
            return "<c r=\"\(reference)\" s=\"\(style)\" t=\"inlineStr\"><is><t xml:space=\"preserve\">\(escaped)</t></is></c>"
        case .integer(let value):
            return "<c r=\"\(reference)\"><v>\(value)</v></c>"
        case .amount(let value):
            guard value.isFinite else { return "" }
            let amountStyle = value.rounded() == value ? 4 : 0
            return "<c r=\"\(reference)\" s=\"\(amountStyle)\"><v>\(value)</v></c>"
        case .date(let value), .dateTime(let value):
            let seconds = value.timeIntervalSince1970 + Double(TimeZone.current.secondsFromGMT(for: value))
            let serial = seconds / 86_400 + 25_569
            let dateStyle: Int
            if case .date = cell {
                dateStyle = 2
            } else {
                dateStyle = 3
            }
            return "<c r=\"\(reference)\" s=\"\(dateStyle)\"><v>\(serial)</v></c>"
        case .blank:
            return ""
        }
    }

    private static func xmlText(_ value: String) -> String {
        let validUnits = value.utf16.prefix(32_767).filter { $0 == 9 || $0 == 10 || $0 == 13 || (32...0xFFFD).contains($0) }
        let text = String(decoding: validUnits, as: UTF16.self)
        return text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "\r", with: "&#13;")
    }
}

private enum WorkbookExportError: Error {
    case sizeLimit
}

// XLSX uses a ZIP container. Store the XML parts with standard ZIP32 headers.
private struct WorkbookZip {
    private var contents = Data()
    private var directory = Data()
    private var entryCount: UInt16 = 0

    mutating func add(_ path: String, xml: String) throws {
        let name = Data(path.utf8)
        let body = Data(("<?xml version=\"1.0\" encoding=\"UTF-8\"?>" + xml).utf8)
        guard let offset = UInt32(exactly: contents.count),
              let length = UInt32(exactly: body.count),
              let nameLength = UInt16(exactly: name.count),
              entryCount < UInt16.max else { throw WorkbookExportError.sizeLimit }

        let checksum = body.withUnsafeBytes { bytes in
            UInt32(crc32(0, bytes.bindMemory(to: UInt8.self).baseAddress, length))
        }
        var fields = Data()
        fields.appendZIP(UInt16(20)) // Version needed
        fields.appendZIP(UInt16(0))  // Flags
        fields.appendZIP(UInt16(0))  // Stored
        fields.appendZIP(UInt16(0))  // MS-DOS time
        fields.appendZIP(UInt16(33)) // 1980-01-01
        fields.appendZIP(checksum)
        fields.appendZIP(length)
        fields.appendZIP(length)
        fields.appendZIP(nameLength)
        fields.appendZIP(UInt16(0)) // Extra length

        contents.appendZIP(UInt32(0x04034b50))
        contents.append(fields)
        contents.append(name)
        contents.append(body)

        directory.appendZIP(UInt32(0x02014b50))
        directory.appendZIP(UInt16(20)) // Version made by
        directory.append(fields)
        directory.appendZIP(UInt16(0)) // Comment length
        directory.appendZIP(UInt16(0)) // Disk number
        directory.appendZIP(UInt16(0)) // Internal attributes
        directory.appendZIP(UInt32(0)) // External attributes
        directory.appendZIP(offset)
        directory.append(name)
        entryCount += 1
    }

    mutating func finish() throws -> Data {
        guard let directoryOffset = UInt32(exactly: contents.count),
              let directoryLength = UInt32(exactly: directory.count) else {
            throw WorkbookExportError.sizeLimit
        }
        contents.append(directory)
        contents.appendZIP(UInt32(0x06054b50))
        contents.appendZIP(UInt16(0)) // Disk number
        contents.appendZIP(UInt16(0)) // Central directory disk
        contents.appendZIP(entryCount)
        contents.appendZIP(entryCount)
        contents.appendZIP(directoryLength)
        contents.appendZIP(directoryOffset)
        contents.appendZIP(UInt16(0)) // Comment length
        return contents
    }
}

private extension Data {
    mutating func appendZIP<T: FixedWidthInteger>(_ value: T) {
        var littleEndian = value.littleEndian
        Swift.withUnsafeBytes(of: &littleEndian) { append(contentsOf: $0) }
    }
}
