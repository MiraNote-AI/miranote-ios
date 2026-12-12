import Foundation

/// A /cutout the image service answered about the picture itself
/// (miranote-api #167), in words the user can act on. Said here rather
/// than in BackendError's status table, which every endpoint shares.
public enum CutoutError: LocalizedError, Equatable {
    /// 404 for a cutout of something named: the detectors found nothing
    /// by that name.
    case notFound
    /// 422: nothing in the picture stands out, and no name was given.
    case noSubject
    /// 422 for any other answer about the picture: the matte could not
    /// read it, or could not hand it back.
    case uncuttable

    public var errorDescription: String? {
        switch self {
        case .notFound:
            return String(appCopy: "Couldn't find that in this picture. Try naming it differently.")
        case .noSubject:
            return String(appCopy: """
                Nothing in this picture stands out to cut out. \
                Name what to cut out, or try a different picture.
                """)
        case .uncuttable:
            return String(appCopy: "That picture couldn't be cut out. Try a different one.")
        }
    }

    /// /cutout's 422 for a picture with nothing to lift and no name given:
    /// `NO_SUBJECT_DETAIL` in miranote-api `poc/image-generation/main.py`.
    private static let noSubjectDetail = "nothing in that picture stands out to cut out; "
        + "name what to cut out, or try a different picture"

    /// A failed /cutout by its status and body: a 404 for a `named`
    /// cutout, or a 422 whose `detail` is a sentence about the picture.
    /// Anything else stays the BackendError it was, so its status text,
    /// a 503's included, reads as before. FastAPI's own 422 for a request
    /// it could not parse has a list in `detail`, and stays one too.
    static func from(status: Int, detail: String?, named: Bool) -> Error {
        if status == 404, named { return CutoutError.notFound }
        guard status == 422, let data = detail?.data(using: .utf8),
              let body = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let sentence = body["detail"] as? String else {
            return BackendError.server(status: status, detail: detail)
        }
        return sentence == noSubjectDetail ? CutoutError.noSubject : CutoutError.uncuttable
    }
}
