import 'package:cupertino_ui/cupertino_ui.dart' show CupertinoDialogAction;
import 'package:material_ui/material_ui.dart';
import 'package:saber/components/home/grid_folders.dart';
import 'package:saber/components/theming/adaptive_alert_dialog.dart';
import 'package:saber/data/file_manager/file_manager.dart';
import 'package:saber/i18n/strings.g.dart';
import 'package:saber/pages/editor/editor.dart';

class MoveToFolderResult {
  const new({required this.targetFolder, required this.fileName});

  /// Target folder with leading and trailing slash, e.g. `/` or `/Math/`.
  final String targetFolder;

  /// Desired note name without extension.
  final String fileName;

  String get fullPathWithoutExtension => '$targetFolder$fileName';
}

/// Dialog allowing the user to pick an existing folder (or create a new one)
/// and optionally rename the note before moving it from the editor or Whiteboard.
class MoveToFolderDialog extends StatefulWidget {
  const new({
    super.key,
    required this.initialFolder,
    required this.initialFileName,
    required this.currentFullPathWithExt,
    required this.isWhiteboard,
  });

  final String initialFolder;
  final String initialFileName;
  final String currentFullPathWithExt;
  final bool isWhiteboard;

  static Future<MoveToFolderResult?> show(
    BuildContext context, {
    required String initialFolder,
    required String initialFileName,
    required String currentFullPathWithExt,
    required bool isWhiteboard,
  }) {
    return showDialog<MoveToFolderResult>(
      context: context,
      builder: (_) => MoveToFolderDialog(
        initialFolder: initialFolder,
        initialFileName: initialFileName,
        currentFullPathWithExt: currentFullPathWithExt,
        isWhiteboard: isWhiteboard,
      ),
    );
  }

  @override
  State<MoveToFolderDialog> createState() => _MoveToFolderDialogState();
}

class _MoveToFolderDialogState extends State<MoveToFolderDialog> {
  final _formKey = GlobalKey<FormState>();
  late final _nameController = TextEditingController(
    text: widget.initialFileName,
  );

  late String _currentFolder;
  DirectoryChildren? _currentFolderChildren;
  String? _resolvedUniqueName;

  @override
  void initState() {
    super.initState();
    _currentFolder = widget.initialFolder;
    if (!_currentFolder.startsWith('/')) _currentFolder = '/$_currentFolder';
    if (!_currentFolder.endsWith('/')) _currentFolder = '$_currentFolder/';
    _nameController.addListener(_updateResolvedName);
    _loadCurrentFolder();
  }

  @override
  void dispose() {
    _nameController.removeListener(_updateResolvedName);
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _loadCurrentFolder() async {
    _currentFolderChildren = await FileManager.getChildrenOfDirectory(
      _currentFolder,
    );
    await _updateResolvedName();
  }

  Future<void> _updateResolvedName() async {
    final desired = _nameController.text.trim();
    if (desired.isEmpty || FileManager.validateFilename(desired) != null) {
      if (mounted) setState(() => _resolvedUniqueName = null);
      return;
    }

    final uniquePath = await FileManager.suffixFilePathToMakeItUnique(
      '$_currentFolder$desired',
      intendedExtension: Editor.extension,
      currentPath: widget.isWhiteboard ? null : widget.currentFullPathWithExt,
    );
    final uniqueName = uniquePath.substring(uniquePath.lastIndexOf('/') + 1);
    if (mounted) {
      setState(() {
        _resolvedUniqueName = uniqueName != desired ? uniqueName : null;
      });
    }
  }

  Future<void> _createFolder(String folderName) async {
    final folderPath = '$_currentFolder$folderName';
    await FileManager.createFolder(folderPath);
    await _loadCurrentFolder();
  }

  void _navigateToFolder(String folder) {
    setState(() {
      if (folder == '..') {
        _currentFolder = _currentFolder.substring(
          0,
          _currentFolder.lastIndexOf('/', _currentFolder.length - 2) + 1,
        );
      } else {
        _currentFolder = '$_currentFolder$folder/';
      }
      _currentFolderChildren = null;
    });
    _loadCurrentFolder();
  }

  void _submit() {
    if (!(_formKey.currentState?.validate() ?? false)) return;
    final name = _nameController.text.trim();
    Navigator.of(context).pop(
      MoveToFolderResult(targetFolder: _currentFolder, fileName: name),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isCzech = LocaleSettings.currentLocale == AppLocale.cs;
    final title = widget.isWhiteboard
        ? (isCzech ? 'Přesunout tabuli do složky' : 'Move whiteboard to folder')
        : (isCzech ? 'Přesunout do složky' : 'Move to folder');
    final nameLabel = isCzech ? 'Název poznámky' : 'Note name';
    final moveLabel = t.home.moveNote.move;

    return AdaptiveAlertDialog(
      title: Text(title),
      content: SizedBox(
        width: 320,
        height: 360,
        child: Column(
          crossAxisAlignment: .start,
          children: [
            Form(
              key: _formKey,
              child: TextFormField(
                controller: _nameController,
                decoration: InputDecoration(
                  labelText: nameLabel,
                  isDense: true,
                  border: const OutlineInputBorder(),
                ),
                validator: (value) =>
                    FileManager.validateFilename(value?.trim() ?? ''),
                onFieldSubmitted: (_) => _submit(),
              ),
            ),
            const SizedBox(height: 10),
            Text(
              _currentFolder,
              style: TextTheme.of(context).labelLarge,
              maxLines: 1,
              overflow: .ellipsis,
            ),
            const SizedBox(height: 6),
            Expanded(
              child: CustomScrollView(
                slivers: [
                  GridFolders(
                    isAtRoot: _currentFolder == '/',
                    crossAxisCount: 3,
                    onTap: _navigateToFolder,
                    createFolder: _createFolder,
                    doesFolderExist: (String folderName) {
                      return _currentFolderChildren?.directories.contains(
                            folderName,
                          ) ??
                          false;
                    },
                    renameFolder: (String oldName, String newName) async {
                      final oldPath = '$_currentFolder$oldName';
                      await FileManager.renameDirectory(oldPath, newName);
                      await _loadCurrentFolder();
                    },
                    isFolderEmpty: (String folderName) async {
                      final folderPath = '$_currentFolder$folderName';
                      final children = await FileManager.getChildrenOfDirectory(
                        folderPath,
                      );
                      return children?.isEmpty ?? true;
                    },
                    deleteFolder: (String folderName) async {
                      final folderPath = '$_currentFolder$folderName';
                      await FileManager.deleteDirectory(folderPath);
                      await _loadCurrentFolder();
                    },
                    folders: [
                      for (final dir
                          in _currentFolderChildren?.directories ?? const [])
                        dir,
                    ],
                  ),
                ],
              ),
            ),
            if (_resolvedUniqueName != null) ...[
              const SizedBox(height: 6),
              Text(
                t.home.moveNote.renamedTo(newName: _resolvedUniqueName!),
                style: TextTheme.of(context).bodySmall,
              ),
            ],
          ],
        ),
      ),
      actions: [
        CupertinoDialogAction(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(t.common.cancel),
        ),
        CupertinoDialogAction(
          isDefaultAction: true,
          onPressed: _submit,
          child: Text(moveLabel),
        ),
      ],
    );
  }
}
