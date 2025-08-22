import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show ImageFilter;

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:file_picker/file_picker.dart';
import 'package:just_audio/just_audio.dart';
import 'package:path/path.dart' as p;
import 'package:hive/hive.dart';
import 'package:hive_flutter/hive_flutter.dart';
import 'package:permission_handler/permission_handler.dart';

void main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Hive.initFlutter();
  await Hive.openBox('favorites');
  runApp(const SaurqvApp());
}

// ---------------- THEME DATA ----------------
class AppTheme {
  final Color primary;
  final Color secondary;
  final Gradient gradient;

  const AppTheme({required this.primary, required this.secondary, required this.gradient});
}

const themes = [
  AppTheme(
    primary: Color(0xFF7C3AED),
    secondary: Color(0xFFFF2D95),
    gradient: LinearGradient(colors: [Color(0xFF2A174A), Color(0xFF0F1021)], begin: Alignment.topLeft, end: Alignment.bottomRight),
  ),
  AppTheme(
    primary: Color(0xFF0D47A1),
    secondary: Color(0xFF00BCD4),
    gradient: LinearGradient(colors: [Color(0xFF0D47A1), Color(0xFF006064)], begin: Alignment.topLeft, end: Alignment.bottomRight),
  ),
  AppTheme(
    primary: Color(0xFFFF9800),
    secondary: Color(0xFFFFEB3B),
    gradient: LinearGradient(colors: [Color(0xFFFF9800), Color(0xFFFFC107)], begin: Alignment.topLeft, end: Alignment.bottomRight),
  ),
];

// ---------------- MAIN APP ----------------
class SaurqvApp extends StatefulWidget {
  const SaurqvApp({super.key});

  @override
  State<SaurqvApp> createState() => _SaurqvAppState();
}

class _SaurqvAppState extends State<SaurqvApp> {
  int themeIndex = 0;

  void nextTheme() {
    setState(() => themeIndex = (themeIndex + 1) % themes.length);
  }

  @override
  Widget build(BuildContext context) {
    final theme = themes[themeIndex];
    return MaterialApp(
      title: 'SAURQV',
      debugShowCheckedModeBanner: false,
      theme: ThemeData.dark().copyWith(
        scaffoldBackgroundColor: const Color(0xFF0D0B14),
        colorScheme: ColorScheme.fromSeed(seedColor: theme.primary, brightness: Brightness.dark, primary: theme.primary, secondary: theme.secondary),
        sliderTheme: SliderThemeData(
          trackHeight: 4,
          activeTrackColor: theme.secondary,
          inactiveTrackColor: Colors.white24,
          thumbColor: theme.secondary,
          overlayColor: theme.secondary.withOpacity(0.25),
          thumbShape: const RoundSliderThumbShape(enabledThumbRadius: 8),
          overlayShape: const RoundSliderOverlayShape(overlayRadius: 16),
        ),
      ),
      home: HomePage(
        theme: theme,
        onThemeChange: nextTheme,
      ),
    );
  }
}

// ---------------- SONG MODEL ----------------
class Song {
  final String name;
  final String? path;
  final Uint8List? bytes;
  Song({required this.name, this.path, this.bytes});
}

// ---------------- HOME PAGE ----------------
class HomePage extends StatefulWidget {
  final AppTheme theme;
  final VoidCallback onThemeChange;

  const HomePage({super.key, required this.theme, required this.onThemeChange});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> with SingleTickerProviderStateMixin {
  final AudioPlayer _player = AudioPlayer();
  List<Song> _songs = [];
  int _currentIndex = 0;
  String? _folderPath;
  bool shuffle = false;
  bool repeat = false;
  final Box favorites = Hive.box('favorites');
  late AnimationController _rotationController;

  @override
  void initState() {
    super.initState();
    _rotationController = AnimationController(vsync: this, duration: const Duration(seconds: 20))..repeat();
    _player.setLoopMode(LoopMode.off);
  }

  @override
  void dispose() {
    _player.dispose();
    _rotationController.dispose();
    super.dispose();
  }

  Future<bool> requestStoragePermission() async {
    if (kIsWeb) return true;
    if (Platform.isAndroid) {
      if (await Permission.manageExternalStorage.isDenied) {
        await Permission.manageExternalStorage.request();
      }
      return await Permission.manageExternalStorage.isGranted;
    }
    return true;
  }

  Future<void> pickSongs() async {
    if (!await requestStoragePermission()) {
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Storage permission required!')));
      return;
    }

    if (kIsWeb) {
      final result = await FilePicker.platform.pickFiles(allowMultiple: true, type: FileType.custom, allowedExtensions: const ['mp3', 'm4a'], withData: true);
      if (result != null) {
        setState(() {
          _songs = result.files.where((f) => f.bytes != null).map((f) => Song(name: f.name, bytes: f.bytes)).toList();
          _currentIndex = 0;
        });
        if (_songs.isNotEmpty) playSong(0);
      }
    } else {
      final selectedDirectory = await FilePicker.platform.getDirectoryPath();
      if (selectedDirectory != null) {
        final dir = Directory(selectedDirectory);
        final files = getSongsRecursively(dir);
        setState(() {
          _folderPath = selectedDirectory;
          _songs = files;
          _currentIndex = 0;
        });
        if (_songs.isNotEmpty) playSong(0);
      }
    }
  }

  List<Song> getSongsRecursively(Directory dir) {
    final songs = <Song>[];
    try {
      for (var entity in dir.listSync(recursive: true, followLinks: false)) {
        if (entity is File) {
          final path = entity.path.toLowerCase();
          if (path.endsWith('.mp3') || path.endsWith('.m4a')) songs.add(Song(name: p.basename(entity.path), path: entity.path));
        }
      }
    } catch (e) {
      debugPrint('Error reading folder: $e');
    }
    return songs;
  }

  String _mimeFor(String name) {
    final lower = name.toLowerCase();
    if (lower.endsWith('.m4a') || lower.endsWith('.mp4')) return 'audio/mp4';
    return 'audio/mpeg';
  }

  Future<void> playSong(int index) async {
    if (_songs.isEmpty) return;
    final song = _songs[index];
    try {
      if (kIsWeb) {
        if (song.bytes != null) {
          final uri = Uri.dataFromBytes(song.bytes!, mimeType: _mimeFor(song.name));
          await _player.setAudioSource(AudioSource.uri(uri));
        } else throw 'Web picked file has no bytes.';
      } else {
        if (song.path != null) await _player.setFilePath(song.path!);
        else throw 'Missing file path.';
      }
      await _player.play();
      setState(() => _currentIndex = index);

      // Open playback page
      Navigator.push(
        context,
        MaterialPageRoute(
          builder: (_) => NowPlayingPage(
            player: _player,
            song: song,
            onNext: playNext,
            onPrevious: playPrevious,
            shuffle: shuffle,
            repeat: repeat,
            onShuffleChanged: (v) => setState(() => shuffle = v),
            onRepeatChanged: (v) async {
              setState(() => repeat = v);
              await _player.setLoopMode(repeat ? LoopMode.one : LoopMode.off);
            },
            favorites: favorites,
            onToggleFavorite: toggleFavorite,
            rotationController: _rotationController,
          ),
        ),
      );
    } catch (e) {
      debugPrint('Error playing: $e');
      if (mounted) ScaffoldMessenger.of(context).showSnackBar(const SnackBar(content: Text('Failed to play this file.')));
    }
  }

  void playNext() {
    if (_songs.isEmpty) return;
    int nextIndex;
    if (shuffle) {
      final rand = List.generate(_songs.length, (i) => i)..shuffle();
      nextIndex = rand.firstWhere((i) => i != _currentIndex, orElse: () => _currentIndex);
    } else nextIndex = (_currentIndex + 1) % _songs.length;
    playSong(nextIndex);
  }

  void playPrevious() {
    if (_songs.isEmpty) return;
    final prevIndex = (_currentIndex - 1 + _songs.length) % _songs.length;
    playSong(prevIndex);
  }

  void toggleFavorite(String key) {
    setState(() {
      if (favorites.containsKey(key)) favorites.delete(key);
      else favorites.put(key, true);
    });
  }

  Widget miniPlayer() {
    if (_songs.isEmpty) return const SizedBox();
    final song = _songs[_currentIndex];
    return GestureDetector(
      onTap: () => playSong(_currentIndex),
      child: ClipRRect(
        borderRadius: const BorderRadius.vertical(top: Radius.circular(18)),
        child: BackdropFilter(
          filter: ImageFilter.blur(sigmaX: 14, sigmaY: 14),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
            decoration: BoxDecoration(
              color: const Color(0xCC1A1423),
              boxShadow: [BoxShadow(color: widget.theme.secondary.withOpacity(0.25), blurRadius: 16, offset: const Offset(0, -2))],
            ),
            child: Row(
              children: [
                RotationTransition(
                  turns: _rotationController,
                  child: Container(
                    width: 40,
                    height: 40,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(colors: [Color(0xFF7C3AED), Color(0xFFFF2D95)], begin: Alignment.topLeft, end: Alignment.bottomRight),
                      boxShadow: [BoxShadow(color: Color(0x55FF2D95), blurRadius: 12, spreadRadius: 1)],
                    ),
                    child: const Icon(Icons.music_note, size: 22, color: Colors.white70),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(child: Text(song.name, style: const TextStyle(fontSize: 16, fontWeight: FontWeight.w600, overflow: TextOverflow.ellipsis))),
                IconButton(icon: const Icon(Icons.skip_previous), onPressed: playPrevious),
                StreamBuilder<bool>(
                  stream: _player.playingStream,
                  builder: (_, snap) {
                    final isPlaying = snap.data ?? _player.playing;
                    return IconButton(
                      icon: Icon(isPlaying ? Icons.pause_circle : Icons.play_circle, size: 28),
                      onPressed: () => isPlaying ? _player.pause() : _player.play(),
                    );
                  },
                ),
                IconButton(icon: const Icon(Icons.skip_next), onPressed: playNext),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final gradientBg = widget.theme.gradient;

    return Scaffold(
      extendBodyBehindAppBar: true,
      appBar: AppBar(
        title: const Text('🎵 SAURQV'),
        actions: [
          IconButton(icon: const Icon(Icons.color_lens), onPressed: widget.onThemeChange),
          IconButton(icon: const Icon(Icons.folder_open), onPressed: pickSongs),
          IconButton(icon: shuffle ? const Icon(Icons.shuffle_on) : const Icon(Icons.shuffle), onPressed: () => setState(() => shuffle = !shuffle)),
          IconButton(
            icon: repeat ? const Icon(Icons.repeat_one_on) : const Icon(Icons.repeat),
            onPressed: () async {
              setState(() => repeat = !repeat);
              await _player.setLoopMode(repeat ? LoopMode.one : LoopMode.off);
            },
          ),
        ],
      ),
      body: Container(
        decoration: BoxDecoration(gradient: gradientBg),
        child: Column(
          children: [
            const SizedBox(height: 80),
            if (_folderPath != null || (kIsWeb && _songs.isNotEmpty))
              Container(
                margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  gradient: LinearGradient(colors: [widget.theme.primary, widget.theme.secondary]),
                  borderRadius: BorderRadius.circular(12),
                  boxShadow: const [BoxShadow(color: Color(0x552B2142), blurRadius: 14, offset: Offset(0, 6))],
                ),
                width: double.infinity,
                child: Text(kIsWeb ? 'Files selected: ${_songs.length}' : 'Folder: $_folderPath', style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w600), overflow: TextOverflow.ellipsis),
              ),
            Expanded(
              child: _songs.isEmpty
                  ? const Center(child: Text('No songs found.\nTap the folder icon to select MP3/M4A.', textAlign: TextAlign.center, style: TextStyle(color: Colors.white70)))
                  : ListView.builder(
                padding: const EdgeInsets.only(bottom: 88),
                itemCount: _songs.length,
                itemBuilder: (context, index) {
                  final song = _songs[index];
                  final isCurrent = index == _currentIndex;
                  final isFavorite = favorites.containsKey(song.path ?? song.name);
                  return Container(
                    margin: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: const Color(0x221A1423),
                      borderRadius: BorderRadius.circular(12),
                      boxShadow: [if (isCurrent) const BoxShadow(color: Color(0x552D1B43), blurRadius: 16, offset: Offset(0, 8))],
                      border: Border.all(color: isCurrent ? const Color(0x55FF2D95) : Colors.white10, width: isCurrent ? 1.2 : 0.8),
                    ),
                    child: ListTile(
                      leading: Icon(isCurrent ? Icons.music_note : Icons.audiotrack, color: isCurrent ? const Color(0xFFFF2D95) : Colors.white70),
                      title: Text(song.name, style: TextStyle(fontWeight: isCurrent ? FontWeight.w700 : FontWeight.w500, color: Colors.white, shadows: isCurrent ? const [Shadow(color: Color(0x55FFFFFF), blurRadius: 6)] : null)),
                      trailing: IconButton(
                        icon: Icon(isFavorite ? Icons.favorite : Icons.favorite_border, color: isFavorite ? const Color(0xFFFF5CA9) : Colors.white70),
                        onPressed: () => toggleFavorite(song.path ?? song.name),
                      ),
                      selected: isCurrent,
                      onTap: () => playSong(index),
                    ),
                  );
                },
              ),
            ),
            miniPlayer(),
          ],
        ),
      ),
    );
  }
}

// ---------------- NOW PLAYING PAGE ----------------
class NowPlayingPage extends StatefulWidget {
  final AudioPlayer player;
  final Song song;
  final VoidCallback onNext;
  final VoidCallback onPrevious;
  final bool shuffle;
  final bool repeat;
  final void Function(bool) onShuffleChanged;
  final void Function(bool) onRepeatChanged;
  final Box favorites;
  final void Function(String) onToggleFavorite;
  final AnimationController rotationController;

  const NowPlayingPage({
    super.key,
    required this.player,
    required this.song,
    required this.onNext,
    required this.onPrevious,
    required this.shuffle,
    required this.repeat,
    required this.onShuffleChanged,
    required this.onRepeatChanged,
    required this.favorites,
    required this.onToggleFavorite,
    required this.rotationController,
  });

  @override
  State<NowPlayingPage> createState() => _NowPlayingPageState();
}

class _NowPlayingPageState extends State<NowPlayingPage> {
  Duration _current = Duration.zero;
  Duration _total = Duration.zero;

  @override
  void initState() {
    super.initState();
    widget.player.positionStream.listen((pos) {
      if (mounted) setState(() => _current = pos);
    });
    widget.player.durationStream.listen((dur) {
      if (mounted) setState(() => _total = dur ?? Duration.zero);
    });
  }

  String _formatDuration(Duration d) {
    String twoDigits(int n) => n.toString().padLeft(2, '0');
    final minutes = twoDigits(d.inMinutes.remainder(60));
    final seconds = twoDigits(d.inSeconds.remainder(60));
    return "$minutes:$seconds";
  }

  @override
  Widget build(BuildContext context) {
    final isPlaying = widget.player.playing;
    final isFavorite = widget.favorites.containsKey(widget.song.path ?? widget.song.name);
    final sliderMaxMs = _total.inMilliseconds.toDouble();
    final sliderValMs = _current.inMilliseconds.toDouble().clamp(0.0, sliderMaxMs == 0 ? 1.0 : sliderMaxMs);

    return Scaffold(
      backgroundColor: Colors.transparent,
      body: Container(
        decoration: const BoxDecoration(gradient: LinearGradient(colors: [Color(0xFF1C1033), Color(0xFF0E0A1A)], begin: Alignment.topLeft, end: Alignment.bottomRight)),
        child: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(20),
            child: Column(
              children: [
                Row(
                  children: [
                    IconButton(icon: const Icon(Icons.arrow_back), onPressed: () => Navigator.pop(context)),
                    const SizedBox(width: 8),
                    Expanded(child: Text(widget.song.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(fontSize: 20, fontWeight: FontWeight.w700, shadows: [Shadow(blurRadius: 10, color: Colors.white24)]))),
                    IconButton(icon: Icon(isFavorite ? Icons.favorite : Icons.favorite_border, color: isFavorite ? const Color(0xFFFF5CA9) : Colors.white), onPressed: () {
                      widget.onToggleFavorite(widget.song.path ?? widget.song.name);
                      setState(() {});
                    }),
                  ],
                ),
                const SizedBox(height: 30),
                RotationTransition(
                  turns: widget.rotationController,
                  child: Container(
                    width: 220,
                    height: 220,
                    decoration: const BoxDecoration(
                      shape: BoxShape.circle,
                      gradient: LinearGradient(colors: [Color(0xFF7C3AED), Color(0xFFFF2D95)], begin: Alignment.topLeft, end: Alignment.bottomRight),
                      boxShadow: [BoxShadow(color: Color(0x66FF2D95), blurRadius: 30, spreadRadius: 2)],
                    ),
                    child: const Icon(Icons.music_note, size: 92, color: Colors.white70),
                  ),
                ),
                const SizedBox(height: 40),
                Slider(value: sliderValMs, max: sliderMaxMs == 0 ? 1 : sliderMaxMs, onChanged: (val) => widget.player.seek(Duration(milliseconds: val.toInt()))),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6),
                  child: Row(mainAxisAlignment: MainAxisAlignment.spaceBetween, children: [Text(_formatDuration(_current), style: const TextStyle(color: Colors.white70)), Text(_formatDuration(_total), style: const TextStyle(color: Colors.white70))]),
                ),
                const SizedBox(height: 28),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconButton(icon: const Icon(Icons.skip_previous, size: 40), onPressed: widget.onPrevious),
                  IconButton(icon: Icon(isPlaying ? Icons.pause_circle : Icons.play_circle, size: 64), onPressed: () {
                    isPlaying ? widget.player.pause() : widget.player.play();
                    setState(() {});
                  }),
                  IconButton(icon: const Icon(Icons.skip_next, size: 40), onPressed: widget.onNext),
                ]),
                const SizedBox(height: 16),
                Row(mainAxisAlignment: MainAxisAlignment.center, children: [
                  IconButton(icon: Icon(widget.shuffle ? Icons.shuffle_on : Icons.shuffle), onPressed: () {
                    widget.onShuffleChanged(!widget.shuffle);
                    setState(() {});
                  }),
                  const SizedBox(width: 8),
                  IconButton(icon: Icon(widget.repeat ? Icons.repeat_one_on : Icons.repeat), onPressed: () async {
                    widget.onRepeatChanged(!widget.repeat);
                    await widget.player.setLoopMode(widget.repeat ? LoopMode.one : LoopMode.off);
                    setState(() {});
                  }),
                ]),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
