import Foundation

public protocol AXReading: AnyObject {
    var isTruncated: Bool { get }
    func openPanels() throws -> [AXElementIdentity]
    func goToSheets(panel: AXElementIdentity) throws -> [AXElementIdentity]
    func pathFields(sheet: AXElementIdentity) throws -> [AXElementIdentity]
    func oracleNonce(panel: AXElementIdentity) throws -> String
    func stringValue(_ element: AXElementIdentity, attribute: String) throws -> String?
    func boolValue(_ element: AXElementIdentity, attribute: String) throws -> Bool?
    func documentPath(panel: AXElementIdentity) throws -> String?
    func focusedElement() throws -> AXElementIdentity?
}
