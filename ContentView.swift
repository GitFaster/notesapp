import SwiftUI
import Combine
import CloudKit

// MARK: - CloudKit Debug Helper
struct CKDebug {
    static func log(_ message: String) {
        print("📮 [CloudKit] \(message)")
    }
    static func error(_ message: String) {
        print("❌ [CloudKit Error] \(message)")
    }
    static func record(_ record: CKRecord) {
        print("📝 [CKRecord] ID=\(record.recordID.recordName) Fields=\(record.allKeys())")
    }
}

// MARK: - Entry Point
struct NotesGaryApp: App {
    var body: some Scene {
        WindowGroup {
            NotesHomeView()
        }
    }
}

// MARK: - Model
struct Note: Identifiable, Hashable {
    let id: CKRecord.ID
    var title: String
    var content: String
    var dateCreated: Date
    var lastModified: Date
    var color: Color
    var isPinned: Bool
}

// MARK: - CloudKit Manager
class CloudKitManager {
    static let recordType = "Note"
    private let container = CKContainer(identifier: "iCloud.ravelight.NotesGary")
    private var database: CKDatabase {
        container.privateCloudDatabase
    }
    private let subscriptionID = "notes-changes-subscription"
    
    // Save a new note
    func saveNote(title: String, content: String, color: Color, isPinned: Bool, completion: @escaping (Result<Note, Error>) -> Void) {
        CKDebug.log("Saving note to iCloud… title=\(title)")
        let record = CKRecord(recordType: Self.recordType)
        record["title"] = title as CKRecordValue
        record["content"] = content as CKRecordValue
        let now = Date()
        record["dateCreated"] = now as CKRecordValue
        record["lastModified"] = now as CKRecordValue
        record["colorHex"] = color.toHex() as CKRecordValue
        record["isPinned"] = isPinned as CKRecordValue
        
        CKDebug.record(record)
        
        database.save(record) { savedRecord, error in
            if let error = error {
                CKDebug.error("Save failed: \(error.localizedDescription)")
                completion(.failure(error))
                return
            }
            if let savedRecord = savedRecord {
                CKDebug.log("Save success for record \(savedRecord.recordID.recordName)")
                let note = self.recordToNote(savedRecord)
                completion(.success(note))
            }
        }
    }
    
    func fetchNotes(completion: @escaping (Result<[Note], Error>) -> Void) {
        CKDebug.log("Fetching notes from iCloud…")
        let predicate = NSPredicate(value: true)
        let query = CKQuery(recordType: Self.recordType, predicate: predicate)
        let sort = NSSortDescriptor(key: "dateCreated", ascending: false)
        query.sortDescriptors = [sort]
        
        let operation = CKQueryOperation(query: query)
        operation.resultsLimit = CKQueryOperation.maximumResults
        
        var fetchedNotes: [Note] = []
        
        operation.recordFetchedBlock = { record in
            CKDebug.record(record)
            fetchedNotes.append(self.recordToNote(record))
        }
        
        operation.queryCompletionBlock = { cursor, error in
            DispatchQueue.main.async {
                if let error = error {
                    CKDebug.error("Fetch failed: \(error.localizedDescription)")
                    completion(.failure(error))
                } else {
                    CKDebug.log("Fetched \(fetchedNotes.count) notes.")
                    completion(.success(fetchedNotes))
                }
            }
        }
        
        database.add(operation)
    }
    
    // Delete a note
    func deleteNote(_ note: Note, completion: @escaping (Result<Void, Error>) -> Void) {
        CKDebug.log("Deleting note \(note.id.recordName)")
        database.delete(withRecordID: note.id) { _, error in
            DispatchQueue.main.async {
                if let error = error {
                    CKDebug.error("Delete failed: \(error.localizedDescription)")
                    completion(.failure(error))
                } else {
                    CKDebug.log("Deleted note \(note.id.recordName)")
                    completion(.success(()))
                }
            }
        }
    }
    
    // Update a note
    func updateNote(_ note: Note, completion: @escaping (Result<Note, Error>) -> Void) {
        CKDebug.log("Updating note \(note.id.recordName)")
        database.fetch(withRecordID: note.id) { record, error in
            if let record = record {
                CKDebug.record(record)
                record["title"] = note.title as CKRecordValue
                record["content"] = note.content as CKRecordValue
                record["colorHex"] = note.color.toHex() as CKRecordValue
                record["isPinned"] = note.isPinned as CKRecordValue
                record["lastModified"] = Date() as CKRecordValue
                
                self.database.save(record) { savedRecord, error in
                    DispatchQueue.main.async {
                        if let error = error {
                            CKDebug.error("Update failed: \(error.localizedDescription)")
                            completion(.failure(error))
                        } else if let savedRecord = savedRecord {
                            CKDebug.log("Update success for note \(savedRecord.recordID.recordName)")
                            completion(.success(self.recordToNote(savedRecord)))
                        }
                    }
                }
            } else if let error = error {
                DispatchQueue.main.async {
                    completion(.failure(error))
                }
            }
        }
    }
    
    // Convert CKRecord to Note
    private func recordToNote(_ record: CKRecord) -> Note {
        Note(
            id: record.recordID,
            title: record["title"] as? String ?? "",
            content: record["content"] as? String ?? "",
            dateCreated: record["dateCreated"] as? Date ?? Date(),
            lastModified: record["lastModified"] as? Date ?? (record["dateCreated"] as? Date ?? Date()),
            color: Color(hex: record["colorHex"] as? String ?? "#FFFF00"),  // Default to yellow
            isPinned: record["isPinned"] as? Bool ?? false
        )
    }
    
    func ensureSubscription() {
        database.fetchAllSubscriptions { subscriptions, error in
            if let error = error {
                print("DEBUG: Failed to fetch subscriptions - \(error.localizedDescription)")
                return
            }
            let exists = subscriptions?.contains(where: { $0.subscriptionID == self.subscriptionID }) ?? false
            if !exists {
                let predicate = NSPredicate(value: true)
                let subscription = CKQuerySubscription(recordType: Self.recordType, predicate: predicate, subscriptionID: self.subscriptionID, options: [.firesOnRecordCreation, .firesOnRecordUpdate, .firesOnRecordDeletion])
                let notificationInfo = CKSubscription.NotificationInfo()
                notificationInfo.shouldSendContentAvailable = true
                notificationInfo.alertBody = nil
                subscription.notificationInfo = notificationInfo
                
                self.database.save(subscription) { savedSub, error in
                    if let error = error {
                        print("DEBUG: Failed to save subscription - \(error.localizedDescription)")
                    } else {
                        print("DEBUG: Subscription saved.")
                    }
                }
            }
        }
    }
    
    func fetchChanges(since cursor: CKQueryOperation.Cursor?, completion: @escaping (Result<([Note], CKQueryOperation.Cursor?), Error>) -> Void) {
        CKDebug.log("Fetching changes from iCloud… cursor=\(cursor != nil)")
        var operation: CKQueryOperation
        if let cursor = cursor {
            operation = CKQueryOperation(cursor: cursor)
        } else {
            let predicate = NSPredicate(value: true)
            let query = CKQuery(recordType: Self.recordType, predicate: predicate)
            let sort = NSSortDescriptor(key: "lastModified", ascending: false)
            query.sortDescriptors = [sort]
            operation = CKQueryOperation(query: query)
        }
        var fetchedNotes: [Note] = []
        operation.resultsLimit = CKQueryOperation.maximumResults
        
        operation.recordFetchedBlock = { record in
            CKDebug.record(record)
            fetchedNotes.append(self.recordToNote(record))
        }
        operation.queryCompletionBlock = { newCursor, error in
            DispatchQueue.main.async {
                if let error = error {
                    CKDebug.error("fetchChanges failed: \(error.localizedDescription)")
                    completion(.failure(error))
                } else {
                    CKDebug.log("fetchChanges returned \(fetchedNotes.count) notes.")
                    completion(.success((fetchedNotes, newCursor)))
                }
            }
        }
        database.add(operation)
    }
}

// MARK: - ViewModel
class NotesViewModel: ObservableObject {
    @Published var notes: [Note] = []
    @Published var isSyncing: Bool = false
    @Published var lastSynced: Date? = nil
    @Published var lastCursorData: Data? {
        didSet {
            if let data = lastCursorData {
                do {
                    if let cursor = try NSKeyedUnarchiver.unarchiveTopLevelObjectWithData(data) as? CKQueryOperation.Cursor {
                        serverCursor = cursor
                    }
                } catch {
                    print("DEBUG: Failed to unarchive cursor from data")
                    serverCursor = nil
                }
            } else {
                serverCursor = nil
            }
        }
    }
    
    private var serverCursor: CKQueryOperation.Cursor? {
        didSet {
            if let cursor = serverCursor {
                do {
                    let data = try NSKeyedArchiver.archivedData(withRootObject: cursor, requiringSecureCoding: true)
                    DispatchQueue.main.async {
                        self.lastCursorData = data
                        UserDefaults.standard.set(data, forKey: "NotesServerCursor")
                    }
                } catch {
                    print("DEBUG: Failed to archive cursor")
                }
            } else {
                DispatchQueue.main.async {
                    self.lastCursorData = nil
                    UserDefaults.standard.removeObject(forKey: "NotesServerCursor")
                }
            }
        }
    }
    
    // Preloaded Dating / Flirty Vibe Prompts
    private let datingStarters: [(String, String)] = [
        ("Hey you 👋", "What’s something fun you’ve got going on this week?"),
        ("Good morning ☀️", "Any plans today or should we make one?"),
        ("Quick pick:", "Coffee walk or cozy drinks?"),
        ("Low‑key question:", "What’s your go‑to ‘feel good’ song? I’m stealing recs."),
        ("Food thought:", "Tacos, sushi, or ramen—what are you picking?"),
        ("Spontaneous?", "We’ve got 2 hours free—what are we doing?"),
        ("Photo energy:", "Your pics give ‘good vibes.’ Want to test that IRL?"),
        ("This or that:", "Brunch date or night market?"),
        ("Walk + talk:", "Got a favorite neighborhood to wander?"),
        ("Curious:", "What’s a small thing that instantly makes your day better?")
    ]
    private let flirtyPrompts: [(String, String)] = [
        ("Be honest…", "Would you let me steal your hoodie or your heart first?"),
        ("Quick question:", "If I sent you a selfie right now, what would you rate it?"),
        ("Real talk:", "Do you think we’d have chemistry in person or too much?"),
        ("Curious:", "If I was on your couch right now, what would we be watching—or doing?"),
        ("Tiny confession:", "You’re dangerously my type. Drinks to verify?"),
        ("Hypothetically…", "We hit it off—are you a slow-burn or ‘let’s plan date two’ energy?"),
        ("Serious question:", "Whose hoodie is comfier—yours or mine? We can A/B test."),
        ("Bold take:", "We’d look good together. Prove me right?"),
        ("Flirt check:", "Rate your banter 1–10. I’m an 8 but coachable."),
        ("Your move:", "Pick a day, I’ll pick the spot. Deal?"),
        ("Plot twist:", "You’re cuter than my type. Want to test that theory?"),
        ("Low‑key bold:", "We’d be trouble in the best way. Drinks?"),
        ("Honest take:", "I’d swipe right again. Coffee this week?"),
        ("Tease:", "I bet we’d out‑banter our servers. Prove me wrong?"),
        ("Vibe check:", "We feel like a cozy bar + great playlist. When?")
    ]
    private let startersAddedKey = "DidAddStarters_v2"
    private let cloudKitManager = CloudKitManager()
    
    private struct LocalNote: Codable {
        let title: String
        let content: String
        let dateCreated: Date
        let lastModified: Date
        let colorHex: String
        let isPinned: Bool
    }
    private let localNotesKey = "LocalNotesBackup"
    
    init() {
        if let data = UserDefaults.standard.data(forKey: "NotesServerCursor") {
            lastCursorData = data
        }
    }
    
    func loadNotes() {
        isSyncing = true
        print("DEBUG: Starting loadNotes()")
        
        // 1. Load local notes FIRST (instant UI)
        if let data = UserDefaults.standard.data(forKey: localNotesKey),
           let decoded = try? JSONDecoder().decode([LocalNote].self, from: data) {
            
            let local = decoded.map {
                Note(
                    id: CKRecord.ID(recordName: UUID().uuidString),
                    title: $0.title,
                    content: $0.content,
                    dateCreated: $0.dateCreated,
                    lastModified: $0.lastModified,
                    color: Color(hex: $0.colorHex),
                    isPinned: $0.isPinned
                )
            }
            
            DispatchQueue.main.async {
                print("DEBUG: Loaded \(local.count) local notes first.")
                self.notes = local.sorted {
                    if $0.isPinned == $1.isPinned {
                        return $0.lastModified > $1.lastModified
                    }
                    return $0.isPinned && !$1.isPinned
                }
                print("DEBUG: Notes set to \(self.notes.count) after local load")
            }
        }
        
        cloudKitManager.ensureSubscription()
        
        // 2. Fetch changes from CloudKit since last cursor
        cloudKitManager.fetchChanges(since: serverCursor) { result in
            switch result {
            case .success(let (fetchedNotes, newCursor)):
                DispatchQueue.main.async {
                    if !fetchedNotes.isEmpty {
                        print("DEBUG: Merging \(fetchedNotes.count) notes from CloudKit.")
                        for fetched in fetchedNotes {
                            if let index = self.notes.firstIndex(where: { $0.id == fetched.id }) {
                                self.notes[index] = fetched
                            } else {
                                self.notes.append(fetched)
                            }
                        }
                        self.notes.sort {
                            if $0.isPinned == $1.isPinned {
                                return $0.lastModified > $1.lastModified
                            }
                            return $0.isPinned && !$1.isPinned
                        }
                        print("DEBUG: Total notes after merge: \(self.notes.count)")
                        self.saveLocalBackup()
                    }
                    self.serverCursor = newCursor
                    self.isSyncing = false
                    self.lastSynced = Date()
                }
            case .failure(let error):
                DispatchQueue.main.async {
                    print("DEBUG: CloudKit fetchChanges failed → using local. Error: \(error.localizedDescription)")
                    self.isSyncing = false
                    self.lastSynced = Date()
                }
            }
        }
        
        if !UserDefaults.standard.bool(forKey: startersAddedKey) {
            insertStarterNotes()
            UserDefaults.standard.set(true, forKey: startersAddedKey)
        }
    }
    
    private func insertStarterNotes() {
        let all = datingStarters + flirtyPrompts
        for item in all {
            addNote(title: item.0, content: item.1, color: Color.pink, isPinned: true)
        }
        // Give optimistic inserts time to queue, then force backup + reload
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
            self.saveLocalBackup()
            self.loadNotes()
            print("DEBUG: Forced reload after inserting \(all.count) starters")
        }
    }
    
    func addNote(title: String, content: String, color: Color, isPinned: Bool) {
        isSyncing = true
        // Insert optimistic local note with temporary ID
        let tempID = CKRecord.ID(recordName: UUID().uuidString)
        let now = Date()
        let tempNote = Note(id: tempID, title: title, content: content, dateCreated: now, lastModified: now, color: color, isPinned: isPinned)
        DispatchQueue.main.async {
            self.notes.insert(tempNote, at: 0)
            print("DEBUG: Optimistic insert done, now \(self.notes.count) notes")
        }
        
        cloudKitManager.saveNote(title: title, content: content, color: color, isPinned: isPinned) { result in
            switch result {
            case .success(let note):
                DispatchQueue.main.async {
                    if let index = self.notes.firstIndex(where: { $0.id == tempID }) {
                        self.notes[index] = note
                        self.notes.sort {
                            if $0.isPinned == $1.isPinned {
                                return $0.lastModified > $1.lastModified
                            }
                            return $0.isPinned && !$1.isPinned
                        }
                        self.saveLocalBackup()
                        print("DEBUG: Replaced temp note, total now \(self.notes.count)")
                    }
                    self.isSyncing = false
                }
            case .failure(let error):
                DispatchQueue.main.async {
                    print("Error saving note: \(error.localizedDescription)")
                    // Remove optimistic note on failure
                    if let index = self.notes.firstIndex(where: { $0.id == tempID }) {
                        self.notes.remove(at: index)
                    }
                    self.isSyncing = false
                }
            }
        }
    }
    
    func deleteNote(at offsets: IndexSet) {
        isSyncing = true
        for index in offsets {
            let note = notes[index]
            cloudKitManager.deleteNote(note) { result in
                switch result {
                case .success:
                    DispatchQueue.main.async {
                        self.notes.remove(atOffsets: offsets)
                        self.saveLocalBackup()
                        self.isSyncing = false
                    }
                case .failure(let error):
                    DispatchQueue.main.async {
                        print("Error deleting note: \(error.localizedDescription)")
                        self.isSyncing = false
                    }
                }
            }
        }
    }
    
    func togglePin(for note: Note) {
        isSyncing = true
        var updatedNote = note
        updatedNote.isPinned.toggle()
        cloudKitManager.updateNote(updatedNote) { result in
            switch result {
            case .success(let newNote):
                DispatchQueue.main.async {
                    if let index = self.notes.firstIndex(where: { $0.id == newNote.id }) {
                        self.notes[index] = newNote
                        self.notes.sort {
                            if $0.isPinned == $1.isPinned {
                                return $0.lastModified > $1.lastModified
                            }
                            return $0.isPinned && !$1.isPinned
                        }
                        self.saveLocalBackup()
                    }
                    self.isSyncing = false
                }
            case .failure(let error):
                DispatchQueue.main.async {
                    print("Error updating note: \(error.localizedDescription)")
                    self.isSyncing = false
                }
            }
        }
    }
    
    private func saveLocalBackup() {
        let export = notes.map {
            LocalNote(
                title: $0.title,
                content: $0.content,
                dateCreated: $0.dateCreated,
                lastModified: $0.lastModified,
                colorHex: $0.color.toHex(),
                isPinned: $0.isPinned
            )
        }
        if let data = try? JSONEncoder().encode(export) {
            UserDefaults.standard.set(data, forKey: localNotesKey)
            print("DEBUG: Local notes saved (\(export.count) items)")
        }
    }
}

// MARK: - Views
struct NotesHomeView: View {
    @StateObject private var viewModel = NotesViewModel()
    @State private var showingAddNote = false
    @State private var showingDrawing = false
    
    var body: some View {
        NavigationView {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 160), spacing: 16)], spacing: 16) {
                    ForEach(viewModel.notes) { note in
                        NavigationLink(destination: NoteDetailView(note: note, viewModel: viewModel)) {
                            ZStack(alignment: .topTrailing) {
                                VStack(alignment: .leading, spacing: 8) {
                                    HStack {
                                        Text(note.title.isEmpty ? "Untitled" : note.title)
                                            .font(.headline)
                                            .foregroundColor(note.color.dynamicText)
                                    }
                                    Text(note.content)
                                        .font(.subheadline)
                                        .foregroundColor(note.color.dynamicText.opacity(0.8))
                                        .lineLimit(3)
                                    Spacer()
                                    Text(note.dateCreated, style: .date)
                                        .font(.caption)
                                        .foregroundColor(note.color.dynamicText.opacity(0.7))
                                }
                                .padding()
                                .frame(height: 160)
                                .background(note.color)
                                .cornerRadius(16)
                                .shadow(color: note.color.opacity(0.4), radius: 6, x: 0, y: 4)
                                
                                // PIN BUTTON
                                Button(action: {
                                    viewModel.togglePin(for: note)
                                }) {
                                    Image(systemName: note.isPinned ? "pin.fill" : "pin")
                                        .font(.system(size: 18, weight: .bold))
                                        .padding(8)
                                        .background(Color.black.opacity(0.25))
                                        .foregroundColor(.white)
                                        .clipShape(Circle())
                                        .padding(8)
                                }
                            }
                        }
                    }
                }
                .padding()
                .refreshable {
                    viewModel.loadNotes()
                }
            }
            .navigationTitle("NotesGary")
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button(action: {
                        viewModel.isSyncing = true
                        viewModel.loadNotes()
                    }) {
                        HStack(spacing: 6) {
                            Image(systemName: viewModel.isSyncing ? "arrow.clockwise.circle.fill" : "arrow.clockwise.circle")
                                .rotationEffect(viewModel.isSyncing ? Angle(degrees: 360) : Angle(degrees: 0))
                                .animation(viewModel.isSyncing ? .linear(duration: 1).repeatForever(autoreverses: false) : .default, value: viewModel.isSyncing)
                                .font(.title3)
                            
                            VStack(alignment: .leading, spacing: 0) {
                                Text(viewModel.isSyncing ? "Syncing…" : "Synced")
                                    .font(.caption)
                                    .foregroundColor(viewModel.isSyncing ? .orange : .green)
                                
                                if let last = viewModel.lastSynced, !viewModel.isSyncing {
                                    Text(last, style: .time)
                                        .font(.caption2)
                                        .foregroundColor(.gray)
                                }
                            }
                        }
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showingAddNote = true }) {
                        Image(systemName: "plus.circle.fill")
                            .font(.title2)
                    }
                }
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button(action: { showingDrawing = true }) {
                        Image(systemName: "pencil.tip.crop.circle.badge.plus")
                            .font(.title2)
                    }
                }
            }
            .onAppear {
                print("DEBUG: HomeView appeared, loading notes...")
                viewModel.loadNotes()
            }
            .sheet(isPresented: $showingAddNote) {
                AddNoteView(viewModel: viewModel)
            }
            .sheet(isPresented: $showingDrawing) {
                DrawingNoteView(viewModel: viewModel)
            }
        }
    }
}

struct AddNoteView: View {
    @ObservedObject var viewModel: NotesViewModel
    @Environment(\.dismiss) var dismiss
    @State private var title = ""
    @State private var content = ""
    @State private var selectedColor: Color = .yellow
    @State private var isPinned = false
    
    let colors: [Color] = [.yellow, .orange, .pink, .blue, .green, .purple]
    
    var body: some View {
        NavigationView {
            Form {
                Section(header: Text("Title")) {
                    TextField("Enter note title", text: $title)
                }
                Section(header: Text("Content")) {
                    TextEditor(text: $content)
                        .frame(height: 200)
                }
                Section(header: Text("Color")) {
                    HStack {
                        ForEach(colors, id: \.self) { color in
                            Circle()
                                .fill(color)
                                .frame(width: 30, height: 30)
                                .overlay(
                                    Circle()
                                        .stroke(Color.black.opacity(selectedColor == color ? 0.8 : 0), lineWidth: 2)
                                )
                                .onTapGesture {
                                    selectedColor = color
                                }
                        }
                    }
                }
                Toggle("Pin this note", isOn: $isPinned)
            }
            .navigationTitle("New Note")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        viewModel.isSyncing = true
                        viewModel.addNote(title: title, content: content, color: selectedColor, isPinned: isPinned)
                        dismiss()
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") {
                        dismiss()
                    }
                }
            }
        }
    }
}

struct NoteDetailView: View {
    var note: Note
    @ObservedObject var viewModel: NotesViewModel
    @State private var showToast = false
    @State private var toastMessage = ""
    
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text(note.title.isEmpty ? "Untitled" : note.title)
                        .font(.largeTitle)
                        .bold()
                    Spacer()
                    Button(action: {
                        viewModel.togglePin(for: note)
                    }) {
                        Image(systemName: note.isPinned ? "pin.slash.fill" : "pin.fill")
                            .foregroundColor(note.isPinned ? .red : .blue)
                    }
                }
                Text(note.dateCreated, style: .date)
                    .font(.caption)
                    .foregroundColor(.gray)
                Divider()
                Text(note.content)
                    .font(.body)
                    .padding(.top, 5)
                
                Divider().padding(.vertical, 10)
                
                Button(action: {
                    let text = note.content
                    UIPasteboard.general.string = text
                    toastMessage = "Copied for Hinge"
                    showToast = true
                }) {
                    HStack {
                        Image(systemName: "heart.fill")
                            .foregroundColor(.white)
                        Text("Copy to Hinge")
                            .foregroundColor(.white)
                            .bold()
                    }
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Color.pink)
                    .cornerRadius(12)
                    .shadow(color: Color.pink.opacity(0.4), radius: 6, x: 0, y: 4)
                }
                .padding(.top, 10)
                
                // ... (your other copy buttons remain the same - Tinder, Bumble, Snapchat)
                
            }
            .padding()
        }
        .overlay(
            Group {
                if showToast {
                    Text(toastMessage)
                        .foregroundColor(.white)
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .background(Color.black.opacity(0.8))
                        .cornerRadius(12)
                        .transition(.opacity)
                        .onAppear {
                            DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                withAnimation { showToast = false }
                            }
                        }
                        .padding(.bottom, 40)
                        .frame(maxHeight: .infinity, alignment: .bottom)
                }
            }
        )
        .background(note.color.opacity(0.1))
        .navigationTitle("Note Detail")
    }
}

// MARK: - DrawingNoteView
import PencilKit

struct DrawingNoteView: View {
    @ObservedObject var viewModel: NotesViewModel
    @Environment(\.dismiss) var dismiss
    @State private var canvas = PKCanvasView()
    @State private var title = ""
    @State private var color: Color = .yellow
    
    var body: some View {
        NavigationView {
            VStack {
                TextField("Drawing title...", text: $title)
                    .textFieldStyle(.roundedBorder)
                    .padding()
                
                DrawingCanvas(canvas: $canvas)
                    .background(Color(white: 0.95))
                    .cornerRadius(12)
                    .padding()
            }
            .navigationTitle("New Drawing")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        let image = canvas.drawing.image(from: canvas.bounds, scale: 2)
                        if let data = image.jpegData(compressionQuality: 0.9) {
                            let text = "[Drawing attached]"
                            viewModel.addNote(title: title, content: text, color: color, isPinned: false)
                        }
                        dismiss()
                    }
                }
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
    }
}

struct DrawingCanvas: UIViewRepresentable {
    @Binding var canvas: PKCanvasView
    func makeUIView(context: Context) -> PKCanvasView { canvas }
    func updateUIView(_ uiView: PKCanvasView, context: Context) {}
}

// MARK: - Color Extensions
extension Color {
    func toHex() -> String {
        let uiColor = UIColor(self)
        var red: CGFloat = 0
        var green: CGFloat = 0
        var blue: CGFloat = 0
        var alpha: CGFloat = 0
        uiColor.getRed(&red, green: &green, blue: &blue, alpha: &alpha)
        return String(format: "#%02X%02X%02X", Int(red*255), Int(green*255), Int(blue*255))
    }
    
    init(hex: String) {
        var cleaned = hex.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        if cleaned.hasPrefix("#") {
            cleaned.removeFirst()
        }
        var rgbValue: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&rgbValue)
        
        if cleaned.count == 6 {
            self.init(
                red: Double((rgbValue >> 16) & 0xFF) / 255.0,
                green: Double((rgbValue >> 8) & 0xFF) / 255.0,
                blue: Double(rgbValue & 0xFF) / 255.0
            )
        } else {
            self.init(red: 1, green: 1, blue: 1)
        }
    }
    
    var isLight: Bool {
        let ui = UIColor(self)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        let brightness = (0.299*r + 0.587*g + 0.114*b)
        return brightness > 0.6
    }
    
    var dynamicText: Color {
        return self.isLight ? .black : .white
    }
}

