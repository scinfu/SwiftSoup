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
        if mutationOwners!.count >= mutationOwnerCleanupThreshold {
            var compacted: [Weak<Attributes>] = []
            compacted.reserveCapacity(mutationOwners!.count)
            var rebuiltIndex: [ObjectIdentifier: Int] = [:]
            rebuiltIndex.reserveCapacity(mutationOwners!.count + 1)
            for reference in mutationOwners! {
                guard let existing = reference.value else { continue }
                guard existing === owner || existing.containsAttributeIdentity(self, keyChanged: false) else { continue }
                let existingId = ObjectIdentifier(existing)
                guard rebuiltIndex[existingId] == nil else { continue }
                rebuiltIndex[existingId] = compacted.count
                compacted.append(reference)
            }
            mutationOwners = compacted
            mutationOwnerIndex = rebuiltIndex
            mutationOwnerCleanupThreshold = max(16, compacted.count * 2)
            if rebuiltIndex[ownerId] != nil { return }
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
            mutationOwnerCleanupThreshold = 16
        } else {
            mutationOwners = compacted
            mutationOwnerIndex = compacted.count >= 4 ? compactedIndex : nil
            mutationOwnerCleanupThreshold = max(16, compacted.count * 2)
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
            if additionalOwnerNodes != nil {
                let count = additionalOwnerNodes!.count
                if let slot = additionalOwnerNodeIndex?[nodeId], slot < count {
                    if additionalOwnerNodes![slot].value === node { return }
                    if additionalOwnerNodes![slot].value == nil {
                        additionalOwnerNodes![slot] = Weak(node)
                        return
                    }
                } else if additionalOwnerNodeIndex == nil {
                    if count < 4 {
                        var firstFreeSlot: Int? = nil
                        for slot in 0..<count {
                            if let existing = additionalOwnerNodes![slot].value {
                                if existing === node { return }
                            } else if firstFreeSlot == nil {
                                firstFreeSlot = slot
                            }
                        }
                        if let freeSlot = firstFreeSlot {
                            additionalOwnerNodes![freeSlot] = Weak(node)
                        } else {
                            additionalOwnerNodes!.append(Weak(node))
                        }
                        return
                    }
                    var index: [ObjectIdentifier: Int] = [:]
                    index.reserveCapacity(count + 1)
                    for slot in 0..<count {
                        if let existing = additionalOwnerNodes![slot].value {
                            index[ObjectIdentifier(existing)] = slot
                        }
                    }
                    additionalOwnerNodeIndex = index
                    if let slot = index[nodeId], additionalOwnerNodes![slot].value === node { return }
                }
                if additionalOwnerNodes!.count >= additionalOwnerCleanupThreshold {
                    var compacted: [Weak<Node>] = []
                    compacted.reserveCapacity(additionalOwnerNodes!.count)
                    var rebuiltIndex: [ObjectIdentifier: Int] = [:]
                    rebuiltIndex.reserveCapacity(additionalOwnerNodes!.count + 1)
                    for reference in additionalOwnerNodes! {
                        guard let existing = reference.value, existing.attributes === self else { continue }
                        let existingId = ObjectIdentifier(existing)
                        guard rebuiltIndex[existingId] == nil else { continue }
                        rebuiltIndex[existingId] = compacted.count
                        compacted.append(reference)
                    }
                    additionalOwnerNodes = compacted
                    additionalOwnerNodeIndex = rebuiltIndex
                    additionalOwnerCleanupThreshold = Swift.max(16, compacted.count * 2)
                    if rebuiltIndex[nodeId] != nil { return }
                }
                let newSlot = additionalOwnerNodes!.count
                additionalOwnerNodes!.append(Weak(node))
                additionalOwnerNodeIndex?[nodeId] = newSlot
            } else {
                additionalOwnerNodes = [Weak(node)]
            }
        } else {
            // Remove a promoted owner from the secondary list to notify it once.
            if var additional = additionalOwnerNodes {
                additionalOwnerNodes = nil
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
                if additional.isEmpty {
                    additionalOwnerCleanupThreshold = 16
                }
            }
            ownerNode = node
        }
    }

    @usableFromInline
    func removeOwner(_ node: Node) {
        if ownerNode === node {
            ownerNode = nil
            if var extra = additionalOwnerNodes {
                additionalOwnerNodes = nil
                while !extra.isEmpty {
                    let candidate = extra.removeLast().value
                    if let candidate, candidate !== node, candidate.attributes === self {
                        ownerNode = candidate
                        break
                    }
                }
                if extra.isEmpty {
                    additionalOwnerNodeIndex = nil
                    additionalOwnerCleanupThreshold = 16
                } else {
                    additionalOwnerNodes = extra
                    additionalOwnerNodeIndex = nil
                    additionalOwnerCleanupThreshold = Swift.max(16, extra.count * 2)
                }
            }
        } else if var extra = additionalOwnerNodes {
            let nodeId = ObjectIdentifier(node)
            if let slot = additionalOwnerNodeIndex?[nodeId], slot < extra.count {
                if extra[slot].value == nil || extra[slot].value === node {
                    let lastIndex = extra.count - 1
                    if slot != lastIndex {
                        let moved = extra[lastIndex]
                        extra[slot] = moved
                        if let movedNode = moved.value {
                            additionalOwnerNodeIndex?[ObjectIdentifier(movedNode)] = slot
                        }
                    }
                    extra.removeLast()
                    additionalOwnerNodeIndex?.removeValue(forKey: nodeId)
                }
            } else {
                extra.removeAll { reference in
                    guard let existing = reference.value else { return true }
                    return existing === node || existing.attributes !== self
                }
                additionalOwnerNodeIndex = nil
            }
            if extra.isEmpty {
                additionalOwnerNodes = nil
                additionalOwnerNodeIndex = nil
                additionalOwnerCleanupThreshold = 16
            } else {
                additionalOwnerNodes = extra
            }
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
                additionalOwnerCleanupThreshold = 16
            } else {
                additionalOwnerNodes = additional
                additionalOwnerCleanupThreshold = Swift.max(16, additional.count * 2)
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
