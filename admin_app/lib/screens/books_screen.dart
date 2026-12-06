// Books management: list, add, edit, archive and delete.
// Two kinds share this screen: university textbooks (table "books") and
// reading-library books (table "reading_books").
// A PDF can be picked from the phone and uploaded to Supabase Storage
// (bucket "books"), or a PDF URL can be pasted instead.

import 'package:flutter/material.dart';

import '../models/models.dart';
import '../services/supabase_service.dart';

enum BookKind { university, reading }

class BooksScreen extends StatefulWidget {
  const BooksScreen({super.key, required this.kind});

  final BookKind kind;

  @override
  State<BooksScreen> createState() => _BooksScreenState();
}

// Drill-down navigation for university books, mirroring the student
// library app: faculties -> departments -> semesters -> books.
// The reading list keeps the old flat list (no faculty/department).
//
// Card colours cycle red, yellow, blue, brown, green, like the
// student app, so neighbouring cards differ.
const List<Color> _cardPalette = [
  Color(0xFFC62828),
  Color(0xFFF9A825),
  Color(0xFF1565C0),
  Color(0xFF6D4C41),
  Color(0xFF2E7D32),
];

Color _paletteOnColor(Color color) =>
    color == const Color(0xFFF9A825) ? const Color(0xFF3E2723) : Colors.white;

class _BooksScreenState extends State<BooksScreen> {
  late Future<List<dynamic>> _future;

  // Search on the books level only (university books).
  final _search = TextEditingController();
  String _query = '';

  // Faculties + all departments, loaded once (the same Supabase
  // tables the book-edit form already uses).
  List<FacultyRow> _faculties = [];
  List<DepartmentRow> _departments = [];
  bool _facultiesLoaded = false;

  // Book -> linked subject ids + subject id -> subject (name and
  // credits), loaded once for the books list. A failure here only
  // means no credits are shown; the list still works.
  Map<String, List<String>> _bookSubjects = {};
  Map<String, SubjectRow> _subjectsById = {};
  bool _linksLoaded = false;

  // Drill-down position. Level 0 faculties, 1 departments,
  // 2 semesters, 3 books. Level 3 with all three null is
  // «ټول کتابونه» (every book, including books with no department).
  int _level = 0;
  FacultyRow? _faculty;
  DepartmentRow? _department;
  int? _semester;

  @override
  void initState() {
    super.initState();
    _reload();
    if (widget.kind == BookKind.university) {
      // Faculties + departments for the drill-down — the same
      // Supabase tables the book-edit form already uses.
      // A failure here only leaves the lists empty; an error text
      // is shown instead of the faculty cards.
      SupabaseService.fetchFaculties().then((faculties) async {
        final all = <DepartmentRow>[];
        for (final f in faculties) {
          try {
            all.addAll(await SupabaseService.fetchDepartments(f.id));
          } catch (_) {}
        }
        if (mounted) {
          setState(() {
            _faculties = faculties;
            _departments = all;
            _facultiesLoaded = true;
          });
        }
      }).catchError((_) {
        if (mounted) setState(() => _facultiesLoaded = true);
      });
      // Book -> subject links + subjects (name, credits) for the
      // books list, in two bulk queries. Pre-loaded while the admin
      // drills down, so the books level shows credits at once.
      _loadLinks();
    }
  }

  /// Load all book_subjects links + all subjects (id, name,
  /// credits). A failure only leaves the maps empty — books still
  /// list, just without a subject / credits line.
  Future<void> _loadLinks() async {
    try {
      final links = await SupabaseService.fetchAllBookSubjects();
      final subjects = await SupabaseService.fetchAllSubjectsById();
      if (mounted) {
        setState(() {
          _bookSubjects = links;
          _subjectsById = subjects;
          _linksLoaded = true;
        });
      }
    } catch (_) {
      if (mounted) setState(() => _linksLoaded = true);
    }
  }

  /// The book's FIRST linked subject (name + credits), or null when
  /// the book has no linked subject. Credits come from the real
  /// subjects data — never invented.
  SubjectRow? _firstLinkedSubject(BookRow book) {
    final ids = _bookSubjects[book.id];
    if (ids == null || ids.isEmpty) return null;
    for (final id in ids) {
      final subject = _subjectsById[id];
      if (subject != null) return subject;
    }
    return null;
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  /// Semester count for a department, from the departments table.
  /// Falls back to 8, and 10 for general-vet (DVM, 10 semesters).
  int _semesterCount(DepartmentRow dept) {
    if (dept.semesters > 0) return dept.semesters;
    return dept.code == 'general-vet' ? 10 : 8;
  }

  /// Department id -> faculty id, for faculty book counts.
  Map<String, String> get _deptFaculty => {
        for (final d in _departments) d.id: d.facultyId,
      };

  /// Books in the current drill-down scope (faculty / department /
  /// semester), ignoring the search text.
  List<BookRow> _scoped(List<BookRow> items) {
    return items.where((book) {
      if (_faculty != null &&
          _deptFaculty[book.departmentId] != _faculty!.id) {
        return false;
      }
      if (_department != null && book.departmentId != _department!.id) {
        return false;
      }
      if (_semester != null && book.semesterNumber != _semester) {
        return false;
      }
      return true;
    }).toList();
  }

  /// A book matches when it is in scope AND matches the search text
  /// (title in English or Pashto, or author).
  List<dynamic> _filtered(List<dynamic> items) {
    final q = _query.trim().toLowerCase();
    return items.where((item) {
      final isBook = item is BookRow;
      final title = isBook ? item.title : (item as ReadingBookRow).title;
      final titlePs = isBook
          ? (item.titlePs ?? '')
          : ((item as ReadingBookRow).titlePs ?? '');
      final author = isBook ? item.author : (item as ReadingBookRow).author;
      if (q.isNotEmpty) {
        if (!'$title $titlePs $author'.toLowerCase().contains(q)) {
          return false;
        }
      }
      if (isBook) {
        final book = item as BookRow;
        if (_faculty != null &&
            _deptFaculty[book.departmentId] != _faculty!.id) {
          return false;
        }
        if (_department != null && book.departmentId != _department!.id) {
          return false;
        }
        if (_semester != null && book.semesterNumber != _semester) {
          return false;
        }
      }
      return true;
    }).toList();
  }

  void _clearSearch() {
    setState(() {
      _search.clear();
      _query = '';
    });
  }

  /// One step back up the drill-down (faculties <- departments <-
  /// semesters <- books).
  void _goUp() {
    setState(() {
      if (_level == 3) {
        if (_semester != null) {
          _semester = null;
          _level = 2;
        } else if (_department != null) {
          _department = null;
          _level = 1;
        } else {
          _faculty = null;
          _level = 0;
        }
      } else if (_level == 2) {
        _department = null;
        _semester = null;
        _level = 1;
      } else if (_level == 1) {
        _faculty = null;
        _department = null;
        _semester = null;
        _level = 0;
      }
    });
  }

  /// AppBar title: the breadcrumb path, e.g.
  /// «پوهنځی / څانګه / سمستر ۳».
  String get _appBarTitle {
    if (widget.kind != BookKind.university) return 'د مطالعې کتابونه';
    switch (_level) {
      case 0:
        return 'درسي کتابونه';
      case 1:
        return _faculty?.namePs ?? 'درسي کتابونه';
      case 2:
        return '${_faculty?.namePs ?? ''} / ${_department?.namePs ?? ''}';
      default:
        if (_faculty == null &&
            _department == null &&
            _semester == null) {
          return 'ټول کتابونه';
        }
        final parts = <String>[];
        if (_faculty != null) parts.add(_faculty!.namePs);
        if (_department != null) parts.add(_department!.namePs);
        if (_semester != null) parts.add('سمستر $_semester');
        return parts.join(' / ');
    }
  }

  /// One navigation card: coloured icon, bold name, small count
  /// subtitle, chevron — the same style as the student app.
  Widget _navCard({
    required int index,
    required IconData icon,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    final color = _cardPalette[index % _cardPalette.length];
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: ListTile(
        leading: CircleAvatar(
          backgroundColor: color,
          child: Icon(icon, color: _paletteOnColor(color)),
        ),
        title: Text(
          title,
          style: Theme.of(context).textTheme.titleMedium?.copyWith(
                fontWeight: FontWeight.bold,
              ),
        ),
        subtitle: Text(subtitle),
        trailing: const Icon(Icons.arrow_forward_ios, size: 16),
        onTap: onTap,
      ),
    );
  }

  /// Level 0: all faculties, plus a «ټول کتابونه» card at the end
  /// for every book (including books with no department set).
  Widget _buildFacultiesLevel(List<BookRow> books) {
    if (!_facultiesLoaded) {
      return const Center(child: CircularProgressIndicator());
    }
    if (_faculties.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('پوهنځی ونه شوې ښودلای — انټرنېټ وګورئ'),
        ),
      );
    }
    return ListView.builder(
      itemCount: _faculties.length + 1,
      itemBuilder: (context, index) {
        if (index == _faculties.length) {
          return _navCard(
            index: index,
            icon: Icons.menu_book,
            title: 'ټول کتابونه',
            subtitle: '${books.length} کتابونه',
            onTap: () => setState(() {
              _faculty = null;
              _department = null;
              _semester = null;
              _clearSearch();
              _level = 3;
            }),
          );
        }
        final faculty = _faculties[index];
        final deptCount = _departments
            .where((d) => d.facultyId == faculty.id)
            .length;
        final bookCount = books
            .where(
              (b) =>
                  b.departmentId != null &&
                  _deptFaculty[b.departmentId] == faculty.id,
            )
            .length;
        return _navCard(
          index: index,
          icon: Icons.school,
          title: faculty.namePs,
          subtitle: 'څانګې: $deptCount • کتابونه: $bookCount',
          onTap: () => setState(() {
            _faculty = faculty;
            _department = null;
            _semester = null;
            _level = 1;
          }),
        );
      },
    );
  }

  /// Level 1: the chosen faculty's departments.
  Widget _buildDepartmentsLevel(List<BookRow> books) {
    final faculty = _faculty;
    if (faculty == null) return const SizedBox.shrink();
    final list =
        _departments.where((d) => d.facultyId == faculty.id).toList();
    if (list.isEmpty) {
      return const Center(
        child: Padding(
          padding: EdgeInsets.all(24),
          child: Text('په دې پوهنځی کې تر اوسه هېڅ څانګه نشته.'),
        ),
      );
    }
    return ListView.builder(
      itemCount: list.length,
      itemBuilder: (context, index) {
        final dept = list[index];
        final semesters = _semesterCount(dept);
        final bookCount =
            books.where((b) => b.departmentId == dept.id).length;
        return _navCard(
          index: index,
          icon: Icons.account_balance,
          title: dept.namePs,
          subtitle: 'سمسترونه: $semesters • کتابونه: $bookCount',
          onTap: () => setState(() {
            _department = dept;
            _semester = null;
            _level = semesters > 0 ? 2 : 3;
          }),
        );
      },
    );
  }

  /// Level 2: the department's semesters (سمستر ۱…N).
  Widget _buildSemestersLevel(List<BookRow> books) {
    final dept = _department;
    if (dept == null) return const SizedBox.shrink();
    final count = _semesterCount(dept);
    return ListView.builder(
      itemCount: count,
      itemBuilder: (context, index) {
        final semester = index + 1;
        final bookCount = books
            .where(
              (b) =>
                  b.departmentId == dept.id &&
                  b.semesterNumber == semester,
            )
            .length;
        final color = _cardPalette[index % _cardPalette.length];
        return Card(
          margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: ListTile(
            leading: CircleAvatar(
              backgroundColor: color,
              child: Text(
                '$semester',
                style: TextStyle(
                  color: _paletteOnColor(color),
                  fontWeight: FontWeight.bold,
                ),
              ),
            ),
            title: Text(
              'سمستر $semester',
              style: Theme.of(context).textTheme.titleMedium?.copyWith(
                    fontWeight: FontWeight.bold,
                  ),
            ),
            subtitle: Text('کتابونه: $bookCount'),
            trailing: const Icon(Icons.arrow_forward_ios, size: 16),
            onTap: () => setState(() {
              _semester = semester;
              _clearSearch();
              _level = 3;
            }),
          ),
        );
      },
    );
  }

  /// Search box above the book list (books level, and the
  /// reading-books list too).
  Widget _buildSearchBox() {
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 12, 12, 0),
      child: TextField(
        controller: _search,
        onChanged: (v) => setState(() => _query = v),
        decoration: InputDecoration(
          hintText: 'د کتاب نوم یا لیکوال وپلټه...',
          prefixIcon: const Icon(Icons.search),
          suffixIcon: _query.isEmpty
              ? null
              : IconButton(
                  icon: const Icon(Icons.clear),
                  onPressed: _clearSearch,
                ),
          border: const OutlineInputBorder(),
        ),
      ),
    );
  }

  /// One book card with edit / delete, as before.
  Widget _bookCard(dynamic item) {
    final title =
        item is BookRow ? item.title : (item as ReadingBookRow).title;
    final author =
        item is BookRow ? item.author : (item as ReadingBookRow).author;
    final id = item is BookRow ? item.id : (item as ReadingBookRow).id;
    final archived = item is BookRow
        ? item.isArchived
        : (item as ReadingBookRow).isArchived;
    final downloads = item is BookRow ? item.downloadCount : null;
    // Publication year (real data; null = unknown, never guessed).
    // Shown for university and reading books alike.
    final year =
        item is BookRow ? item.year : (item as ReadingBookRow).year;
    // The book's linked subject (name + real credits). University
    // books only — reading books have no subject links. No linked
    // subject -> no second line at all (never a fake number).
    final linked =
        item is BookRow ? _firstLinkedSubject(item) : null;
    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      child: ListTile(
        leading: const CircleAvatar(child: Icon(Icons.menu_book)),
        title: Text(title),
        subtitle: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              '$author${year != null ? ' — $year' : ''}${downloads != null ? ' — ډاونلوډ: $downloads' : ''}${archived ? ' — آرشیف' : ''}',
            ),
            if (linked != null) ...[
              const SizedBox(height: 4),
              Wrap(
                spacing: 6,
                crossAxisAlignment: WrapCrossAlignment.center,
                children: [
                  Text(
                    linked.name,
                    style: const TextStyle(fontWeight: FontWeight.bold),
                  ),
                  // Credits only when the subject really has them
                  // (credits 0 in the database means unknown, so no
                  // «۰ کریډیټ» is ever shown).
                  if (linked.credits > 0)
                    Chip(
                      label: Text('${linked.credits} کریډیټ'),
                      labelPadding:
                          const EdgeInsets.symmetric(horizontal: 4),
                      visualDensity: VisualDensity.compact,
                      materialTapTargetSize:
                          MaterialTapTargetSize.shrinkWrap,
                    ),
                ],
              ),
            ],
          ],
        ),
        trailing: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            IconButton(
              icon: const Icon(Icons.edit),
              onPressed: () async {
                final changed = await Navigator.of(context).push<bool>(
                  MaterialPageRoute(
                    builder: (_) => BookFormScreen(
                      kind: widget.kind,
                      existing: item,
                    ),
                  ),
                );
                if (changed == true) _reload();
              },
            ),
            IconButton(
              icon: const Icon(Icons.delete),
              onPressed: () => _delete(id),
            ),
          ],
        ),
      ),
    );
  }

  /// Level 3: the semester's books — search box, count line, and
  /// the book cards with edit / delete, as before.
  Widget _buildBooksLevel(List<BookRow> books) {
    final scoped = _scoped(books);
    final filtered = _filtered(books).whereType<BookRow>().toList();
    return Column(
      children: [
        _buildSearchBox(),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
          child: Align(
            alignment: AlignmentDirectional.centerStart,
            child: Text(
              filtered.length == scoped.length
                  ? '${scoped.length} کتابونه'
                  : '${filtered.length} کتابونه (ټول: ${scoped.length})',
              style: const TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
        ),
        if (filtered.isEmpty)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    _query.isEmpty
                        ? 'په دې ځای کې تر اوسه هېڅ کتاب نشته — د + تڼۍ وکاروئ.'
                        : 'هېڅ کتاب ونه موندل شو',
                  ),
                  if (_query.isNotEmpty) ...[
                    const SizedBox(height: 8),
                    TextButton(
                      onPressed: _clearSearch,
                      child: const Text('سرچ پاک کړئ'),
                    ),
                  ],
                ],
              ),
            ),
          )
        else
          Expanded(
            child: ListView.builder(
              itemCount: filtered.length,
              itemBuilder: (context, index) => _bookCard(filtered[index]),
            ),
          ),
      ],
    );
  }

  void _reload() {
    setState(() {
      _future = widget.kind == BookKind.university
          ? SupabaseService.fetchBooks()
          : SupabaseService.fetchReadingBooks();
    });
  }

  Future<void> _delete(String id) async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('حذف؟'),
        content: const Text('آیا واقعاً دا کتاب حذف کړئ؟'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('نه'),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('هو، حذف یې کړه'),
          ),
        ],
      ),
    );
    if (confirm != true) return;
    try {
      if (widget.kind == BookKind.university) {
        await SupabaseService.deleteBook(id);
      } else {
        await SupabaseService.deleteReadingBook(id);
      }
      _reload();
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تېروتنه: $e')),
        );
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    final isUniversity = widget.kind == BookKind.university;
    return PopScope(
      // Inside the drill-down, the system back button goes one level
      // up instead of leaving the screen.
      canPop: !isUniversity || _level == 0,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && isUniversity && _level > 0) _goUp();
      },
      child: Scaffold(
        appBar: AppBar(
          leading: (isUniversity && _level > 0)
              ? IconButton(
                  icon: const Icon(Icons.arrow_back),
                  onPressed: _goUp,
                )
              : null,
          title: Text(
            _appBarTitle,
            overflow: TextOverflow.ellipsis,
          ),
        ),
        floatingActionButton: (!isUniversity || _level == 3)
            ? FloatingActionButton(
                onPressed: () async {
                  final changed = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => BookFormScreen(
                        kind: widget.kind,
                        initialDepartmentId: _department?.id,
                        initialSemester: _semester,
                      ),
                    ),
                  );
                  if (changed == true) _reload();
                },
                child: const Icon(Icons.add),
              )
            : null,
        body: isUniversity ? _buildUniversityBody() : _buildReadingBody(),
      ),
    );
  }

  /// University books: one FutureBuilder, then the drill-down level.
  Widget _buildUniversityBody() {
    return FutureBuilder<List<dynamic>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('تېروتنه: ${snapshot.error}'),
            ),
          );
        }
        final items = (snapshot.data ?? []).whereType<BookRow>().toList();
        switch (_level) {
          case 0:
            return _buildFacultiesLevel(items);
          case 1:
            return _buildDepartmentsLevel(items);
          case 2:
            return _buildSemestersLevel(items);
          default:
            return _buildBooksLevel(items);
        }
      },
    );
  }

  /// Reading books: flat list with the same search box + count line
  /// as the course-books level (no faculty/department — just search).
  Widget _buildReadingBody() {
    return FutureBuilder<List<dynamic>>(
      future: _future,
      builder: (context, snapshot) {
        if (snapshot.connectionState == ConnectionState.waiting) {
          return const Center(child: CircularProgressIndicator());
        }
        if (snapshot.hasError) {
          return Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('تېروتنه: ${snapshot.error}'),
            ),
          );
        }
        final items = snapshot.data ?? [];
        final filtered = _filtered(items);
        return Column(
          children: [
            _buildSearchBox(),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
              child: Align(
                alignment: AlignmentDirectional.centerStart,
                child: Text(
                  filtered.length == items.length
                      ? '${items.length} کتابونه'
                      : '${filtered.length} کتابونه (ټول: ${items.length})',
                  style: const TextStyle(fontWeight: FontWeight.bold),
                ),
              ),
            ),
            if (items.isEmpty)
              const Expanded(
                child: Center(
                  child: Text('تر اوسه هېڅ کتاب نشته — د + تڼۍ وکاروئ.'),
                ),
              )
            else if (filtered.isEmpty)
              Expanded(
                child: Center(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Text('هېڅ کتاب ونه موندل شو'),
                      if (_query.isNotEmpty) ...[
                        const SizedBox(height: 8),
                        TextButton(
                          onPressed: _clearSearch,
                          child: const Text('سرچ پاک کړئ'),
                        ),
                      ],
                    ],
                  ),
                ),
              )
            else
              Expanded(
                child: ListView.builder(
                  itemCount: filtered.length,
                  itemBuilder: (context, index) =>
                      _bookCard(filtered[index]),
                ),
              ),
          ],
        );
      },
    );
  }
}

/// Add / edit form for one book.
class BookFormScreen extends StatefulWidget {
  const BookFormScreen({
    super.key,
    required this.kind,
    this.existing,
    this.initialDepartmentId,
    this.initialSemester,
  });

  final BookKind kind;
  final dynamic existing; // BookRow or ReadingBookRow, or null for new.

  /// Prefill when adding from a drill-down position (the department /
  /// semester the admin is already viewing). Ignored when editing.
  final String? initialDepartmentId;
  final int? initialSemester;

  @override
  State<BookFormScreen> createState() => _BookFormScreenState();
}

class _BookFormScreenState extends State<BookFormScreen> {
  final _title = TextEditingController();
  final _subject = TextEditingController();
  final _author = TextEditingController();
  final _pdfUrl = TextEditingController();
  final _category = TextEditingController();
  bool _hasPermission = false;
  bool _isArchived = false;
  bool _busy = false;
  String? _departmentId;
  int? _semesterNumber;
  List<DepartmentRow> _departments = [];

  // Book <-> subject links (DESIGN §3.2). The service layer already
  // has link/unlink/fetch; this screen only drives them.
  List<String> _linkedIds = [];
  List<SubjectRow> _linkedSubjects = [];
  List<SubjectRow> _availableSubjects = [];
  String? _selectedSubjectToAdd;
  bool _linksLoading = false;
  bool _linksBusy = false;
  String? _linksError;

  @override
  void initState() {
    super.initState();
    final e = widget.existing;
    if (e is BookRow) {
      _title.text = e.title;
      _subject.text = e.subject;
      _author.text = e.author;
      _pdfUrl.text = e.pdfUrl;
      _departmentId = e.departmentId;
      _semesterNumber = e.semesterNumber;
      _isArchived = e.isArchived;
    } else if (e is ReadingBookRow) {
      _title.text = e.title;
      _author.text = e.author;
      _pdfUrl.text = e.pdfUrl;
      _category.text = e.category;
      _hasPermission = e.hasPermission;
      _isArchived = e.isArchived;
    }
    // New book from a drill-down position: prefill its department
    // and semester (an edit keeps its own values).
    _departmentId ??= widget.initialDepartmentId;
    _semesterNumber ??= widget.initialSemester;
    if (widget.kind == BookKind.university) {
      // Departments for the dropdown. A failure here only leaves the
      // dropdown empty; the admin can still save with no department.
      SupabaseService.fetchFaculties().then((faculties) async {
        final all = <DepartmentRow>[];
        for (final f in faculties) {
          try {
            all.addAll(await SupabaseService.fetchDepartments(f.id));
          } catch (_) {}
        }
        if (mounted) setState(() => _departments = all);
      }).catchError((_) {});
      // Linked subjects + subjects available for linking.
      _loadLinks();
      _loadAvailableSubjects();
    }
  }

  /// The subjects this book is linked to (book_subjects) with their
  /// names resolved via fetchSubjects of the book's department.
  Future<void> _loadLinks() async {
    final existing = widget.existing;
    if (widget.kind != BookKind.university || existing is! BookRow) return;
    setState(() {
      _linksLoading = true;
      _linksError = null;
    });
    try {
      final ids = await SupabaseService.fetchBookSubjects(existing.id);
      var named = <SubjectRow>[];
      if (_departmentId != null) {
        final all = await SupabaseService.fetchSubjects(_departmentId!);
        final byId = {for (final s in all) s.id: s};
        named = [
          for (final id in ids)
            if (byId[id] != null) byId[id]!
        ];
      }
      if (mounted) {
        setState(() {
          _linkedIds = ids;
          _linkedSubjects = named;
          _linksLoading = false;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _linksLoading = false;
          _linksError = 'تړنې ونه شوې ښودلای — انټرنېټ وګورئ';
        });
      }
    }
  }

  /// Subjects of the currently selected department + semester, for
  /// the "add link" dropdown.
  Future<void> _loadAvailableSubjects() async {
    if (widget.kind != BookKind.university) return;
    final dept = _departmentId;
    final sem = _semesterNumber;
    if (dept == null || sem == null) {
      if (mounted) {
        setState(() {
          _availableSubjects = [];
          _selectedSubjectToAdd = null;
        });
      }
      return;
    }
    try {
      final list = await SupabaseService.fetchSubjects(dept, semester: sem);
      if (mounted) {
        setState(() {
          _availableSubjects = list;
          _selectedSubjectToAdd = null;
        });
      }
    } catch (e) {
      if (mounted) {
        setState(() {
          _availableSubjects = [];
          _linksError = 'مضمونونه ونه شوې ښودلای — انټرنېټ وګورئ';
        });
      }
    }
  }

  Future<void> _addLink() async {
    final bookId = (widget.existing as BookRow?)?.id;
    final subjectId = _selectedSubjectToAdd;
    if (bookId == null || bookId.isEmpty || subjectId == null) return;
    setState(() => _linksBusy = true);
    try {
      await SupabaseService.linkBookToSubject(bookId, subjectId);
      await _loadLinks();
      await _loadAvailableSubjects();
    } catch (e) {
      if (mounted) {
        setState(() => _linksError = 'تړنه ونه شوه — انټرنېټ وګورئ');
      }
    } finally {
      if (mounted) setState(() => _linksBusy = false);
    }
  }

  Future<void> _removeLink(String subjectId) async {
    final bookId = (widget.existing as BookRow?)?.id;
    if (bookId == null || bookId.isEmpty) return;
    try {
      await SupabaseService.unlinkBookFromSubject(bookId, subjectId);
      await _loadLinks();
      await _loadAvailableSubjects();
    } catch (e) {
      if (mounted) {
        setState(() => _linksError = 'تړنه ونه شوه ړنګه — انټرنېټ وګورئ');
      }
    }
  }

  @override
  void dispose() {
    _title.dispose();
    _subject.dispose();
    _author.dispose();
    _pdfUrl.dispose();
    _category.dispose();
    super.dispose();
  }

  Future<void> _pickPdf() async {
    setState(() => _busy = true);
    try {
      final url = await SupabaseService.pickAndUploadPdf();
      _pdfUrl.text = url;
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('PDF اپلوډ شو.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تېروتنه: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _save() async {
    if (_title.text.trim().isEmpty || _pdfUrl.text.trim().isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('نوم او PDF لینک اړین دي.')),
      );
      return;
    }
    setState(() => _busy = true);
    try {
      if (widget.kind == BookKind.university) {
        final existing = widget.existing as BookRow?;
        final book = BookRow(
          id: existing?.id ?? '',
          title: _title.text.trim(),
          subject: _subject.text.trim(),
          author: _author.text.trim(),
          pdfUrl: _pdfUrl.text.trim(),
          departmentId: _departmentId,
          semesterNumber: _semesterNumber,
          downloadCount: existing?.downloadCount ?? 0,
          isArchived: _isArchived,
          // Keep the stable app id / Pashto title / year on edit; the
          // service only sends them when set (pre-migration safe).
          appId: existing?.appId,
          titlePs: existing?.titlePs,
          year: existing?.year,
        );
        if (existing == null) {
          await SupabaseService.addBook(book);
        } else {
          await SupabaseService.updateBook(book);
        }
      } else {
        if (!_hasPermission) {
          if (mounted) {
            ScaffoldMessenger.of(context).showSnackBar(
              const SnackBar(
                content: Text(
                  'یوازې هغه کتابونه اضافه کړئ چې قانوني اجازه لري.',
                ),
              ),
            );
          }
          setState(() => _busy = false);
          return;
        }
        final existing = widget.existing as ReadingBookRow?;
        final book = ReadingBookRow(
          id: existing?.id ?? '',
          title: _title.text.trim(),
          author: _author.text.trim(),
          category: _category.text.trim(),
          pdfUrl: _pdfUrl.text.trim(),
          hasPermission: _hasPermission,
          isArchived: _isArchived,
          // Keep the stable app id / Pashto title / year on edit
          // (reading-book edit is delete + add, so without these the
          // new row would get a fresh generated app id).
          appId: existing?.appId,
          titlePs: existing?.titlePs,
          year: existing?.year,
        );
        if (existing == null) {
          await SupabaseService.addReadingBook(book);
        } else {
          // Reading-book edit is done as delete + add to keep this
          // first version simple; the record keeps the same title.
          await SupabaseService.deleteReadingBook(book.id);
          await SupabaseService.addReadingBook(book);
        }
      }
      if (mounted) Navigator.of(context).pop(true);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('تېروتنه: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// "مضمونونه" section: the book's linked subjects with a remove
  /// button each, plus a dropdown to link a new subject. Links need
  /// the saved book id, so a new (unsaved) book only gets a hint.
  Widget _buildLinksSection() {
    final isNew = widget.existing == null;
    final unlinked = _availableSubjects
        .where((s) => !_linkedIds.contains(s.id))
        .toList();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            const Text(
              'مضمونونه',
              style: TextStyle(fontWeight: FontWeight.bold, fontSize: 16),
            ),
            const SizedBox(height: 8),
            if (isNew)
              const Text(
                'لومړی کتاب خوندي کړئ، بیا مضمونونه ورسره وتړئ',
              )
            else ...[
              if (_linksLoading)
                const Center(child: CircularProgressIndicator())
              else if (_linkedSubjects.isEmpty && _linkedIds.isEmpty)
                const Text('تر اوسه هېڅ مضمون سره نه دی تړلی.')
              else ...[
                ..._linkedSubjects.map(
                  (s) => Row(
                    children: [
                      Expanded(
                        child: Text('${s.name} — سمستر ${s.semesterNumber}'),
                      ),
                      IconButton(
                        icon: const Icon(Icons.close),
                        tooltip: 'ړنګول',
                        onPressed: () => _removeLink(s.id),
                      ),
                    ],
                  ),
                ),
                // Linked ids whose names could not be resolved
                // (e.g. the book has no department set yet).
                ..._linkedIds
                    .where(
                      (id) => !_linkedSubjects.any((s) => s.id == id),
                    )
                    .map(
                      (id) => Row(
                        children: [
                          const Expanded(child: Text('مضمون')),
                          IconButton(
                            icon: const Icon(Icons.close),
                            tooltip: 'ړنګول',
                            onPressed: () => _removeLink(id),
                          ),
                        ],
                      ),
                    ),
              ],
              const SizedBox(height: 8),
              if (_departmentId == null)
                const Text('لومړی څانګه وټاکئ')
              else if (_semesterNumber == null)
                const Text('لومړی سمستر وټاکئ')
              else if (unlinked.isEmpty)
                const Text('په دې سمستر کې هېڅ مضمون نشته')
              else
                Row(
                  children: [
                    Expanded(
                      child: DropdownButtonFormField<String>(
                        value: _selectedSubjectToAdd,
                        decoration: const InputDecoration(
                          labelText: 'مضمون',
                          border: OutlineInputBorder(),
                        ),
                        items: unlinked
                            .map(
                              (s) => DropdownMenuItem(
                                value: s.id,
                                child: Text(s.name),
                              ),
                            )
                            .toList(),
                        onChanged: (v) =>
                            setState(() => _selectedSubjectToAdd = v),
                      ),
                    ),
                    const SizedBox(width: 8),
                    FilledButton(
                      onPressed: (_selectedSubjectToAdd == null || _linksBusy)
                          ? null
                          : _addLink,
                      child: const Text('مضمون اضافه کړه'),
                    ),
                  ],
                ),
              if (_linksError != null) ...[
                const SizedBox(height: 8),
                Text(
                  _linksError!,
                  style: const TextStyle(color: Colors.red),
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isUniversity = widget.kind == BookKind.university;
    final isEdit = widget.existing != null;
    return Scaffold(
      appBar: AppBar(
        title: Text(
          isEdit
              ? (isUniversity ? 'کتاب بدلول' : 'د مطالعې کتاب بدلول')
              : (isUniversity ? 'نوی درسي کتاب' : 'نوی د مطالعې کتاب'),
        ),
      ),
      body: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextField(
            controller: _title,
            decoration: const InputDecoration(
              labelText: 'د کتاب نوم',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          if (isUniversity)
            TextField(
              controller: _subject,
              decoration: const InputDecoration(
                labelText: 'مضمون',
                border: OutlineInputBorder(),
              ),
            ),
          if (isUniversity) const SizedBox(height: 12),
          TextField(
            controller: _author,
            decoration: const InputDecoration(
              labelText: 'لیکوال',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 12),
          if (!isUniversity)
            TextField(
              controller: _category,
              decoration: const InputDecoration(
                labelText: 'کټګوري (لکه: پښتو ادبیات)',
                border: OutlineInputBorder(),
              ),
            ),
          if (!isUniversity) const SizedBox(height: 12),
          if (isUniversity && _departments.isNotEmpty)
            DropdownButtonFormField<String>(
              initialValue: _departmentId,
              decoration: const InputDecoration(
                labelText: 'څانګه',
                border: OutlineInputBorder(),
              ),
              items: _departments
                  .map(
                    (d) => DropdownMenuItem(
                      value: d.id,
                      child: Text(d.namePs),
                    ),
                  )
                  .toList(),
              onChanged: (v) {
                setState(() => _departmentId = v);
                _loadLinks();
                _loadAvailableSubjects();
              },
            ),
          if (isUniversity && _departments.isNotEmpty)
            const SizedBox(height: 12),
          if (isUniversity)
            DropdownButtonFormField<int>(
              initialValue: _semesterNumber,
              decoration: const InputDecoration(
                labelText: 'سمستر',
                border: OutlineInputBorder(),
              ),
              items: List.generate(
                10,
                (i) => DropdownMenuItem(
                  value: i + 1,
                  child: Text('سمستر ${i + 1}'),
                ),
              ),
              onChanged: (v) {
                setState(() => _semesterNumber = v);
                _loadAvailableSubjects();
              },
            ),
          if (isUniversity) const SizedBox(height: 12),
          if (isUniversity) _buildLinksSection(),
          if (isUniversity) const SizedBox(height: 12),
          TextField(
            controller: _pdfUrl,
            decoration: const InputDecoration(
              labelText: 'PDF لینک',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 8),
          OutlinedButton.icon(
            onPressed: _busy ? null : _pickPdf,
            icon: const Icon(Icons.upload_file),
            label: const Text('له ټېلېفون څخه PDF اپلوډ کړئ'),
          ),
          if (!isUniversity)
            CheckboxListTile(
              title: const Text('قانوني اجازه لري'),
              value: _hasPermission,
              onChanged: (v) =>
                  setState(() => _hasPermission = v ?? false),
            ),
          CheckboxListTile(
            title: const Text('آرشیف (پټ)'),
            value: _isArchived,
            onChanged: (v) => setState(() => _isArchived = v ?? false),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _save,
            child: _busy
                ? const SizedBox(
                    height: 20,
                    width: 20,
                    child: CircularProgressIndicator(strokeWidth: 2),
                  )
                : const Text('خوندي کول'),
          ),
        ],
      ),
    );
  }
}
