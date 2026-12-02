//
//  PGLMissingPhotoTests.swift
//  RiftEffectsTests
//
//  Created by Claude on 12/2/26.
//  Copyright © 2026 Will Loew-Blosser. All rights reserved.
//

import Testing
import CoreImage
import CoreData
import UIKit

@testable import RiftEffects

/// Saved photos no longer in the Photos library (PGLMissingPhoto) are kept on save at
/// their saved position until the user removes them in the save sheet.
@MainActor
@Suite struct PGLMissingPhotoTests {

    let missingA = "AAAAAAAA-0000-0000-0000-000000000000:001:missingA"
    let missingB = "BBBBBBBB-0000-0000-0000-000000000000:001:missingB"

    @Test func mergePutsMissingBackAtSavedPositions() {
        let missing = [PGLMissingPhoto(cloudId: "m2", storedIndex: 2),
                       PGLMissingPhoto(cloudId: "m0", storedIndex: 0)]
        let merged = PGLImageList.mergeMissing(missing, into: ["a", "b", "c"])
        #expect(merged == ["m0", "a", "m2", "b", "c"])
    }

    @Test func mergeClampsPositionsPastTheEnd() {
        // images removed since the load - the missing photo goes at the end
        let merged = PGLImageList.mergeMissing([PGLMissingPhoto(cloudId: "m9", storedIndex: 9)], into: ["a"])
        #expect(merged == ["a", "m9"])
    }

    @Test func removeMissingPhotoMarksTheListChanged() {
        let list = PGLImageList()
        let kept = PGLMissingPhoto(cloudId: "keep", storedIndex: 0)
        let removed = PGLMissingPhoto(cloudId: "remove", storedIndex: 1)
        list.missingPhotos = [kept, removed]

        list.removeMissingPhoto(id: removed.id)
        #expect(list.missingPhotos == [kept])
        #expect(list.missingPhotosChanged)
    }

    @Test func missingPhotosAreNotInTheDisplaySequence() {
        let list = PGLImageList()
        list.missingPhotos = [PGLMissingPhoto(cloudId: missingA, storedIndex: 0)]
        #expect(list.isEmpty())
        #expect(list.assetIDs.isEmpty)
        #expect(list.increment() == nil)
    }

    @Test func saveKeepsMissingIdsUntilRemoved() throws {
        let container = try PGLInMemoryStore.makeContainer(name: "PGLMissingPhotoTests")
        let moContext = container.viewContext
        let filter = try #require(PGLSourceFilter(filter: "CIDissolveTransition"))
        let imageParm = try #require(filter.attribute(nameKey: kCIInputImageKey) as? PGLFilterAttributeImage)

        // every saved photo of the list is missing - nothing displays
        let list = PGLImageList()
        let photoA = PGLMissingPhoto(cloudId: missingA, storedIndex: 0)
        let photoB = PGLMissingPhoto(cloudId: missingB, storedIndex: 1)
        list.missingPhotos = [photoA, photoB]
        imageParm.inputCollection = list

        imageParm.createNewCDImageParm(moContext: moContext)
        #expect(imageParm.storedParmImage?.inputAssets?.assetIDs == [missingA, missingB])

        // the user removes one row in the save sheet and saves
        list.removeMissingPhoto(id: photoA.id)
        imageParm.createNewCDImageParm(moContext: moContext)
        #expect(imageParm.storedParmImage?.inputAssets?.assetIDs == [missingB])
        #expect(!list.missingPhotosChanged)

        // removing the last row saves an empty list
        list.removeMissingPhoto(id: photoB.id)
        imageParm.createNewCDImageParm(moContext: moContext)
        #expect(imageParm.storedParmImage?.inputAssets?.assetIDs == [String]())
    }

    /// the load notice picks the catalog's singular or plural form by count
    @Test func missingPhotosNoticeUsesPluralForms() throws {
        let key = "%d photos used by this stack are no longer in the Photos library. They are skipped for display and kept with the stack. Use Save to see or remove them."
        let appBundle = Bundle(for: PGLImageList.self)
        func message(_ locale: String, _ count: Int) throws -> String {
            let path = try #require(appBundle.path(forResource: locale, ofType: "lproj"))
            let bundle = try #require(Bundle(path: path))
            // as the app formats it - plural rules come from the current (test device) locale
            return String.localizedStringWithFormat(NSLocalizedString(key, bundle: bundle, comment: ""), count)
        }
        let englishOne = try message("en", 1)
        #expect(englishOne.hasPrefix("1 photo used by this stack is"), "\(englishOne)")
        #expect(try message("en", 2).hasPrefix("2 photos used by this stack are"))
        #expect(try message("de", 1).hasPrefix("1 Foto dieses Stapels ist"))
        #expect(try message("de", 3).hasPrefix("3 Fotos dieses Stapels sind"))
        #expect(try message("cs", 1).hasPrefix("1 fotka"))
            // Czech few (3 fotky) / other (5 fotek) need a Czech device locale - not checked here
    }

    @Test func clonedListKeepsMissingPhotos() throws {
        let filter = try #require(PGLSourceFilter(filter: "CIDissolveTransition"))
        let targetParm = try #require(filter.attribute(nameKey: kCIInputTargetImageKey))
        let list = PGLImageList()
        list.missingPhotos = [PGLMissingPhoto(cloudId: missingA, storedIndex: 3)]
        let clone = list.clone(toParm: targetParm)
        #expect(clone.missingPhotos.map({ $0.cloudId }) == [missingA])
    }
}
