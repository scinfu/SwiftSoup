// Mutable references can be shared through put/addAll and retained after removal.
// Observe weakly, and validate membership by identity before every notification.
// This avoids adding callbacks or an owner allocation to deferred parser attributes.
internal extension Attribute {
    func observeMutations(in owner: Attributes) {
        // Callers have just obtained this attribute from, or inserted it into,
        // owner. Re-reading a singly owned list must not rescan the whole list
        // once per attribute. Mutation notifications still validate membership.
        if let owners = mutationOwners, owners.count == 1, owners[0].value === owner { return }
        if mutationOwners == nil {
            mutationOwners = [Weak(owner)]
            return
        }
        let currentCount = mutationOwners!.count
        if currentCount <= 8 && mutationOwnerIndex == nil {
            // For small shared lists, prune dead and removed secondary owners in O(1)
            // using identity lookup without scanning large attribute arrays.
            mutationOwners?.removeAll { reference in
                guard let existing = reference.value else { return true }
                return existing !== owner && !existing.containsAttributeIdentity(self, keyChanged: false)
            }
            if mutationOwners?.contains(where: { $0.value === owner }) == true { return }
            mutationOwners?.append(Weak(owner))
            return
        }

        let ownerId = ObjectIdentifier(owner)
        if mutationOwnerIndex == nil {
            var index: [ObjectIdentifier: Int] = [:]
            index.reserveCapacity(currentCount + 1)
            for slot in 0..<currentCount {
                if let existing = mutationOwners![slot].value {
                    index[ObjectIdentifier(existing)] = slot
                }
            }
            mutationOwnerIndex = index
        }
        if let slot = mutationOwnerIndex?[ownerId], slot < mutationOwners!.count {
            if mutationOwners![slot].value === owner { return }
            if mutationOwners![slot].value == nil {
                mutationOwners![slot] = Weak(owner)
                return
            }
        }
        let newSlot = mutationOwners!.count
        mutationOwners!.append(Weak(owner))
        mutationOwnerIndex?[ownerId] = newSlot
    }

    func notifyMutationOwners(
        keyChanged: Bool,
        newKeyHasUppercase: Bool = false,
        skippingOwner: Attributes? = nil
    ) {
        guard let owners = mutationOwners, !owners.isEmpty else { return }
        if owners.count == 1 {
            guard let owner = owners[0].value else {
                mutationOwners = nil
                mutationOwnerIndex = nil
                return
            }
            if owner === skippingOwner {
                return
            }
            if !owner.containsAttributeIdentity(self, keyChanged: keyChanged) {
                mutationOwners = nil
                mutationOwnerIndex = nil
                return
            }
            owner.attributeDidMutate(keyChanged: keyChanged, newKeyHasUppercase: newKeyHasUppercase)
            return
        }

        var compacted: [Weak<Attributes>] = []
        compacted.reserveCapacity(owners.count)
        var compactedIndex: [ObjectIdentifier: Int]? = owners.count >= 4 ? [:] : nil
        compactedIndex?.reserveCapacity(owners.count)
        var toNotify: [Attributes] = []
        toNotify.reserveCapacity(owners.count)

        for reference in owners {
            guard let owner = reference.value else { continue }
            if owner === skippingOwner {
                let slot = compacted.count
                compacted.append(reference)
                compactedIndex?[ObjectIdentifier(owner)] = slot
                continue
            }
            guard owner.containsAttributeIdentity(self, keyChanged: keyChanged) else { continue }
            let slot = compacted.count
            compacted.append(reference)
            compactedIndex?[ObjectIdentifier(owner)] = slot
            toNotify.append(owner)
        }

        if compacted.isEmpty {
            mutationOwners = nil
            mutationOwnerIndex = nil
        } else {
            mutationOwners = compacted
            mutationOwnerIndex = compacted.count >= 4 ? compactedIndex : nil
        }

        for owner in toNotify {
            owner.attributeDidMutate(keyChanged: keyChanged, newKeyHasUppercase: newKeyHasUppercase)
        }
    }
}

internal extension Attributes {
    func observeAttributeMutations() {
        for attribute in attributes { attribute.observeMutations(in: self) }
    }

    func attributeDidMutate(keyChanged: Bool, newKeyHasUppercase: Bool = true) {
        if keyChanged {
            invalidateKeyIndex()
            invalidateLowercasedKeysCache()
            if newKeyHasUppercase {
                hasUppercaseKeys = true
            }
        }
        notifyMutationOwners()
    }

    @usableFromInline
    func addOwner(_ node: Node) {
        if ownerNode === node { return }
        if let first = ownerNode, first.attributes === self {
            let nodeId = ObjectIdentifier(node)
            if var additional = additionalOwnerNodes {
                if let index = additionalOwnerNodeIndex,
                   let slot = index[nodeId],
                   slot < additional.count {
                    if additional[slot].value === node { return }
                    if additional[slot].value == nil {
                        additional[slot] = Weak(node)
                        additionalOwnerNodes = additional
                        return
                    }
                } else if additionalOwnerNodeIndex == nil {
                    if additional.count < 4 {
                        for slot in 0..<additional.count {
                            if let existing = additional[slot].value {
                                if existing === node { return }
                            } else {
                                additional[slot] = Weak(node)
                                additionalOwnerNodes = additional
                                return
                            }
                        }
                        additional.append(Weak(node))
                        additionalOwnerNodes = additional
                        return
                    }
                    var index: [ObjectIdentifier: Int] = [:]
                    index.reserveCapacity(additional.count + 1)
                    for slot in 0..<additional.count {
                        if let existing = additional[slot].value {
                            index[ObjectIdentifier(existing)] = slot
                        }
                    }
                    additionalOwnerNodeIndex = index
                    if let slot = index[nodeId], additional[slot].value === node { return }
                }
                let newSlot = additional.count
                additional.append(Weak(node))
                additionalOwnerNodes = additional
                additionalOwnerNodeIndex?[nodeId] = newSlot
            } else {
                additionalOwnerNodes = [Weak(node)]
            }
        } else {
            // Remove a promoted owner from the secondary list to notify it once.
            if var additional = additionalOwnerNodes {
                let nodeId = ObjectIdentifier(node)
                if let slot = additionalOwnerNodeIndex?[nodeId],
                   slot < additional.count,
                   additional[slot].value === node {
                    additional.remove(at: slot)
                    additionalOwnerNodeIndex = nil
                } else {
                    additional.removeAll { reference in
                        guard let owner = reference.value else { return true }
                        return owner === node || owner.attributes !== self
                    }
                    additionalOwnerNodeIndex = nil
                }
                additionalOwnerNodes = additional.isEmpty ? nil : additional
            }
            ownerNode = node
        }
    }

    @usableFromInline
    func notifyMutationOwners() {
        // Shared collections may outlive their nodes. Release expired observer
        // boxes and restore the single-owner fast path when the primary expires.
        if var additional = additionalOwnerNodes {
            var compacted: [Weak<Node>] = []
            compacted.reserveCapacity(additional.count)
            for reference in additional {
                guard let node = reference.value, node.attributes === self else { continue }
                compacted.append(reference)
            }
            additional = compacted
            if ownerNode?.attributes !== self {
                ownerNode = nil
                if let promoted = additional.first?.value {
                    ownerNode = promoted
                    additional.removeFirst()
                }
            }
            if additional.isEmpty {
                additionalOwnerNodes = nil
                additionalOwnerNodeIndex = nil
            } else {
                additionalOwnerNodes = additional
                if additional.count >= 4 {
                    var index: [ObjectIdentifier: Int] = [:]
                    index.reserveCapacity(additional.count)
                    for (slot, ref) in additional.enumerated() {
                        if let node = ref.value {
                            index[ObjectIdentifier(node)] = slot
                        }
                    }
                    additionalOwnerNodeIndex = index
                } else {
                    additionalOwnerNodeIndex = nil
                }
            }
        } else if ownerNode?.attributes !== self {
            ownerNode = nil
        }

        func notify(_ node: Node) {
            guard node.attributes === self else { return }
            if let element = node as? Element {
                element.markAttributeQueryIndexesDirty()
            } else {
                node.bumpTextMutationVersion()
            }
            node.markSourceDirty()
        }
        if let ownerNode { notify(ownerNode) }
        if let additionalOwnerNodes {
            for reference in additionalOwnerNodes {
                if let owner = reference.value { notify(owner) }
            }
        }
    }

    // Query indexes and getters must agree when keys differ only in case or a
    // direct rename introduces duplicates. Use existing key maps for large lists;
    // the fallback compares at most three preceding attributes, without a set.
    func forEachEffectiveAttribute(_ visit: (Attribute, ByteSlice) -> Void) {
        ensureMaterialized()
        if hasUppercaseKeys { ensureLowercasedKeyIndex() } else { ensureKeyIndex() }
        let index = hasUppercaseKeys ? lowercasedKeyIndex : keyIndex
        for (offset, attribute) in attributes.enumerated() {
            let key = hasUppercaseKeys ? attribute.lowerKeySlice() : attribute.keySlice
            if let index {
                guard index[key] == offset else { continue }
            } else if attributes[..<offset].contains(where: {
                Self.equalsIgnoreCase($0.keySlice, key)
            }) {
                continue
            }
            visit(attribute, key)
        }
    }
}
