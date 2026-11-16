/// The bridge rules the contracts tool checks on scanned declarations.
enum BridgeRules {
    /// The name and duplicate rules of each bridge type, which the bridge macros also report.
    ///
    /// The tool checks them as well because it may read sources that are never compiled (a web repository's CI).
    static func checkEachType(_ bridges: [ScannedBridge]) -> [ContractDiagnostic] {
        var diagnostics: [ContractDiagnostic] = []
        for bridge in bridges {
            if let namespace = bridge.namespace,
                let issue = BridgeNameRules.checkName(
                    namespace, for: "bridge namespace in \(bridge.typeName)", atRoot: true, attribute: "@JSBridge")
            {
                diagnostics.append(ContractDiagnostic(.error, issue.message, at: bridge.namespacePosition))
            }
            for method in bridge.methods {
                if let issue = BridgeNameRules.checkName(
                    method.jsName,
                    for: "method '\(method.swiftName)' in \(bridge.typeName)",
                    atRoot: bridge.isRoot,
                    attribute: "@JSMethod"
                ) {
                    diagnostics.append(ContractDiagnostic(.error, issue.message, at: method.position))
                }
            }
            for property in bridge.properties {
                if let issue = BridgeNameRules.checkName(
                    property.jsName,
                    for: "property '\(property.swiftName)' in \(bridge.typeName)",
                    atRoot: bridge.isRoot,
                    attribute: "@JSProperty"
                ) {
                    diagnostics.append(ContractDiagnostic(.error, issue.message, at: property.position))
                }
            }
            let duplicates = BridgeNameRules.duplicateMembers(
                methods: bridge.methods.map { BridgeNameRules.Member(jsName: $0.jsName, swiftName: $0.swiftName) },
                properties: bridge.properties.map { BridgeNameRules.Member(jsName: $0.jsName, swiftName: $0.swiftName) }
            )
            for duplicate in duplicates {
                switch duplicate {
                case .method(let index):
                    let method = bridge.methods[index]
                    let message = BridgeNameRules.duplicateMethodMessage(
                        method.jsName, kind: bridge.kind, typeName: bridge.typeName)
                    diagnostics.append(ContractDiagnostic(.error, message, at: method.position))
                case .property(let index):
                    let property = bridge.properties[index]
                    let message = BridgeNameRules.duplicatePropertyMessage(
                        property.jsName, kind: bridge.kind, typeName: bridge.typeName)
                    diagnostics.append(ContractDiagnostic(.error, message, at: property.position))
                case .path(let propertyIndex, let methodIndex):
                    let property = bridge.properties[propertyIndex]
                    let message = BridgeNameRules.duplicateMemberPathMessage(
                        path: BridgeNameRules.path(namespace: bridge.namespace, member: property.jsName),
                        property: property.swiftName,
                        method: bridge.methods[methodIndex].swiftName,
                        typeName: bridge.typeName
                    )
                    diagnostics.append(ContractDiagnostic(.error, message, at: property.position))
                }
            }
        }
        return diagnostics
    }

    /// The rules across bridge types: one root bridge, unique namespaces, unique paths, and no path equal to a
    /// namespace. The runtime checks the same when the bridges are registered.
    static func checkAcrossTypes(_ bridges: [ScannedBridge]) -> [ContractDiagnostic] {
        var diagnostics: [ContractDiagnostic] = []

        let roots = bridges.filter(\.isRoot)
        if roots.count > 1 {
            let names = roots.map(\.qualifiedName).joined(separator: ", ")
            for root in roots.dropFirst() {
                diagnostics.append(
                    ContractDiagnostic(
                        .error,
                        "Multiple @JSRootBridge types found (\(names)). Only one root bridge is allowed per "
                            + "application.",
                        at: root.position
                    )
                )
            }
        }

        var namespaceOwners: [String: ScannedBridge] = [:]
        var duplicateNamespaceBridges: Set<Int> = []
        for (index, bridge) in bridges.enumerated() {
            guard let namespace = bridge.namespace else { continue }
            if let owner = namespaceOwners[namespace] {
                duplicateNamespaceBridges.insert(index)
                diagnostics.append(
                    ContractDiagnostic(
                        .error,
                        "Duplicate bridge namespace '\(namespace)' declared in \(bridge.kind) \(bridge.qualifiedName). "
                            + "It is already declared by \(owner.kind) \(owner.qualifiedName).",
                        at: bridge.namespacePosition
                    )
                )
            } else {
                namespaceOwners[namespace] = bridge
            }
        }

        // Paths of different bridges. Duplicates within one type are reported by the per-type rules, and the members
        // of a bridge whose namespace is already taken are not compared again.
        var pathOwners: [String: (bridge: Int, description: String)] = [:]
        for (index, bridge) in bridges.enumerated() where !duplicateNamespaceBridges.contains(index) {
            if !bridge.isRoot && bridge.namespace == nil { continue }
            let members =
                bridge.methods.map {
                    (kind: "method", jsName: $0.jsName, swiftName: $0.swiftName, position: $0.position)
                }
                + bridge.properties.map {
                    (kind: "property", jsName: $0.jsName, swiftName: $0.swiftName, position: $0.position)
                }
            for member in members {
                let path = BridgeNameRules.path(namespace: bridge.namespace, member: member.jsName)
                let description = "\(member.kind) '\(member.swiftName)' in \(bridge.qualifiedName)"
                if let owner = pathOwners[path] {
                    if owner.bridge != index {
                        diagnostics.append(
                            ContractDiagnostic(
                                .error,
                                "Duplicate protocol path '\(path)' found in \(description). Collides with "
                                    + "\(owner.description).",
                                at: member.position
                            )
                        )
                    }
                } else {
                    pathOwners[path] = (index, description)
                }
                if let namespaceOwner = namespaceOwners[path] {
                    diagnostics.append(
                        ContractDiagnostic(
                            .error,
                            "Path collision: the path '\(path)' of \(description) equals the namespace of "
                                + "\(namespaceOwner.kind) \(namespaceOwner.qualifiedName). A name cannot be both a "
                                + "root member and a namespace.",
                            at: member.position
                        )
                    )
                }
            }
        }
        return diagnostics
    }
}
