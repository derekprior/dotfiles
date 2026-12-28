// Makes small copies of PDFs and photos to upload to Homebox.
// Takes files, and folders with any number of subfolders.
// The copies go in a new "For Homebox" folder beside them, in the same subfolders.
// The setup script builds this into the Finder Quick Action.
import Quartz
import UniformTypeIdentifiers

let pdfLimit = 5_000_000   // bytes; above this, a PDF's pages become images
let pageDPI = 200.0
let photoSize = 1600       // pixels on the long side
let quality = 0.7          // JPEG, from 0 to 1
let listLimit = 12         // lines to show for each kind of result

struct Problem: LocalizedError {
  let errorDescription: String?
  init(_ message: String) { errorDescription = message }
}

// Apple's filter shrinks the images and keeps the text. Some PDFs stay large, or even grow.
func shrinkPDF(_ file: URL) throws -> (Data, note: String) {
  guard let pdf = PDFDocument(url: file) else { throw Problem("can't read this PDF") }
  if pdf.isLocked { throw Problem("this PDF needs a password") }

  let filter = QuartzFilter(url: URL(fileURLWithPath: "/System/Library/Filters/Reduce File Size.qfilter"))
  guard let filter, let small = pdf.dataRepresentation(options: ["QuartzFilter": filter]) else {
    throw Problem("can't compress this PDF")
  }
  let original = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
  if min(small.count, original) <= pdfLimit { return (small, "") }

  let images = try pagesAsImages(pdf)
  return images.count < small.count ? (images, ", pages are now images") : (small, "")
}

func pagesAsImages(_ pdf: PDFDocument) throws -> Data {
  let result = PDFDocument()
  for index in 0..<pdf.pageCount {
    let page = pdf.page(at: index)!
    var size = page.bounds(for: .cropBox).size
    if page.rotation % 180 != 0 { size = NSSize(width: size.height, height: size.width) }

    let pixels = NSSize(width: size.width * pageDPI / 72, height: size.height * pageDPI / 72)
    let image = page.thumbnail(of: pixels, for: .cropBox)
    let options: [PDFPage.ImageInitializationOption: Any] = [
      .mediaBox: NSRect(origin: .zero, size: size), .compressionQuality: quality,
    ]
    guard let imagePage = PDFPage(image: image, options: options) else {
      throw Problem("can't turn page \(index + 1) into an image")
    }
    result.insert(imagePage, at: index)
  }
  guard let data = result.dataRepresentation() else { throw Problem("can't save the page images") }
  return data
}

func shrinkPhoto(_ file: URL) throws -> Data {
  let resize: [CFString: Any] = [
    kCGImageSourceCreateThumbnailFromImageAlways: true,
    kCGImageSourceCreateThumbnailWithTransform: true,  // turn it the right way up
    kCGImageSourceThumbnailMaxPixelSize: photoSize,
  ]
  let save: [CFString: Any] = [
    kCGImageDestinationLossyCompressionQuality: quality,
    kCGImageDestinationBackgroundColor: CGColor.white,
  ]
  let data = NSMutableData()
  guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
    let image = CGImageSourceCreateThumbnailAtIndex(source, 0, resize as CFDictionary),
    let jpeg = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
  else { throw Problem("can't read this photo") }
  CGImageDestinationAddImage(jpeg, image, save as CFDictionary)
  guard CGImageDestinationFinalize(jpeg) else { throw Problem("can't save this photo as a JPEG") }
  return data as Data
}

// Adds a number to the name if it's taken: "For Homebox 2", "photo 2.jpg".
func unusedURL(in folder: URL, name: String, ext: String = "") -> URL {
  let suffix = ext.isEmpty ? "" : "." + ext
  var url = folder.appendingPathComponent(name + suffix)
  var number = 2
  while FileManager.default.fileExists(atPath: url.path) {
    url = folder.appendingPathComponent("\(name) \(number)\(suffix)")
    number += 1
  }
  return url
}

// Finds the files to look at in a folder. Leaves out hidden files, links and packages such as apps.
func filesInside(_ folder: URL, onError: @escaping (URL, Error) -> Void) -> [URL] {
  let everything = FileManager.default.enumerator(
    at: folder, includingPropertiesForKeys: [.isRegularFileKey],
    options: [.skipsHiddenFiles, .skipsPackageDescendants, .producesRelativePathURLs],
    errorHandler: { onError($0, $1); return true })
  let files = (everything?.allObjects as? [URL] ?? []).filter {
    (try? $0.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true
  }
  return files.sorted { $0.relativePath.localizedStandardCompare($1.relativePath) == .orderedAscending }
}

func contentType(_ file: URL) throws -> UTType {
  try file.resourceValues(forKeys: [.contentTypeKey]).contentType ?? .data
}

func isSupported(_ type: UTType) -> Bool { type.conforms(to: .pdf) || type.conforms(to: .image) }

// Saves a small copy and returns both sizes.
func prepare(_ file: URL, in folder: URL) throws -> (before: Int, after: Int, note: String) {
  let type = try contentType(file)
  guard isSupported(type) else { throw Problem("not a PDF or a photo") }
  let before = try file.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
  let name = file.deletingPathExtension().lastPathComponent

  let isPDF = type.conforms(to: .pdf)
  let (small, note) = isPDF ? try shrinkPDF(file) : (try shrinkPhoto(file), "")

  try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

  // Homebox can't take other photo types, such as HEIC, so those are always converted.
  if small.count >= before, [.pdf, .jpeg, .png].contains(type) {
    try FileManager.default.copyItem(at: file, to: unusedURL(in: folder, name: name, ext: file.pathExtension))
    return (before, before, ", already small")
  }
  try small.write(to: unusedURL(in: folder, name: name, ext: isPDF ? "pdf" : "jpg"))
  return (before, small.count, note)
}

func size(_ bytes: Int) -> String { bytes.formatted(.byteCount(style: .file)) }

func show(_ lines: [String]) {
  if lines.isEmpty { return }
  lines.prefix(listLimit).forEach { print($0) }
  if lines.count > listLimit { print("…and \(lines.count - listLimit) more") }
  print()
}

let selected = CommandLine.arguments.dropFirst().map { URL(fileURLWithPath: $0) }
// Saving beside the item nearest the top level keeps the copies out of the selected folders.
guard let top = selected.min(by: { $0.pathComponents.count < $1.pathComponents.count }) else {
  print("Usage: prepare-for-homebox <PDF, photo or folder>...")
  exit(1)
}
let results = unusedURL(in: top.deletingLastPathComponent(), name: "For Homebox")

var failed: [String] = []
var saved: [String] = []
var skipped: [String] = []
var totalBefore = 0
var totalAfter = 0

func save(_ file: URL, as label: String, in folder: URL) {
  do {
    let sizes = try autoreleasepool { try prepare(file, in: folder) }
    saved.append("✓ \(label): \(size(sizes.before)) → \(size(sizes.after))\(sizes.note)")
    totalBefore += sizes.before
    totalAfter += sizes.after
  } catch {
    failed.append("✗ \(label): \(error.localizedDescription)")
  }
}

for item in selected {
  let info = try? item.resourceValues(forKeys: [.isDirectoryKey, .isPackageKey])
  guard info?.isDirectory == true, info?.isPackage == false else {
    save(item, as: item.lastPathComponent, in: results)
    continue
  }

  let files = filesInside(item) { failed.append("✗ \($0.lastPathComponent): \($1.localizedDescription)") }
  for file in files {
    let parent = file.deletingLastPathComponent().lastPathComponent
    let label = "\(parent)/\(file.lastPathComponent)"
    if let type = try? contentType(file), !isSupported(type) {
      skipped.append("- \(label): skipped, not a PDF or a photo")
      continue
    }
    let subfolder = (file.relativePath as NSString).deletingLastPathComponent
    save(file, as: label, in: results.appendingPathComponent(item.lastPathComponent).appendingPathComponent(subfolder))
  }
}

show(failed)
show(saved)
show(skipped)
if saved.isEmpty {
  print("Nothing was saved.")
} else {
  print("\(saved.count) saved, \(size(totalBefore)) → \(size(totalAfter))")
  print("They're in \(results.path)")
}
exit(failed.isEmpty ? 0 : 1)
