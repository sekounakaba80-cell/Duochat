
import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:record/record.dart';
import 'package:audioplayers/audioplayers.dart';
import 'package:image_picker/image_picker.dart';

import 'firebase_options.dart';

final messengerKey = GlobalKey<ScaffoldMessengerState>();

const navy = Color(0xFF102E50);
const blue = Color(0xFF1769AA);
const pale = Color(0xFFEAF2FB);

const supabaseUrl = 'https://mfygzqwtgqczmvgmcasw.supabase.co';
const supabaseKey = 'sb_publishable_bfCwkE9tTZRbBoecCKfS4A_Cr2ErrUy';

const voiceBucket = 'voice-messages';
const profileBucket = 'profile-photos';

final Map<String, Future<Uint8List>?> profileImageCache = {};

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  await Supabase.initialize(
    url: supabaseUrl,
    anonKey: supabaseKey,
    accessToken: () async {
      return FirebaseAuth.instance.currentUser?.getIdToken();
    },
  );

  FirebaseMessaging.onMessage.listen((message) {
    final title = message.notification?.title ?? 'DuoChat';
    final body = message.notification?.body ?? '';

    if (body.isNotEmpty) {
      messengerKey.currentState?.showSnackBar(
        SnackBar(content: Text('$title\n$body')),
      );
    }
  });

  runApp(const DuoChatApp());
}

Future<void> registerNotifications(String uid) async {
  try {
    final messaging = FirebaseMessaging.instance;
    final settings = await messaging.requestPermission();

    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      return;
    }

    final token = await messaging.getToken();
    if (token == null) return;

    final devices = FirebaseFirestore.instance
        .collection('users')
        .doc(uid)
        .collection('devices');

    await devices.doc(token).set({
      'token': token,
      'updatedAt': FieldValue.serverTimestamp(),
    });

    messaging.onTokenRefresh.listen((newToken) async {
      try {
        await devices.doc(newToken).set({
          'token': newToken,
          'updatedAt': FieldValue.serverTimestamp(),
        });
      } catch (e) {
        debugPrint('Erreur renouvellement FCM : $e');
      }
    });
  } catch (e) {
    debugPrint('Erreur notifications : $e');
  }
}

// =====================================================
// PHOTO DE PROFIL
// =====================================================

Future<Uint8List> downloadProfilePhoto(String path) {
  return profileImageCache.putIfAbsent(
    path,
    () => Supabase.instance.client.storage
        .from(profileBucket)
        .download(path),
  )!;
}

class ProfileAvatar extends StatelessWidget {
  final String? photoPath;
  final String name;
  final double radius;

  const ProfileAvatar({
    super.key,
    required this.photoPath,
    required this.name,
    this.radius = 25,
  });

  @override
  Widget build(BuildContext context) {
    final path = photoPath;

    if (path == null || path.isEmpty) {
      return CircleAvatar(
        radius: radius,
        backgroundColor: blue,
        child: Text(
          name.isEmpty ? '?' : name[0].toUpperCase(),
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.bold,
          ),
        ),
      );
    }

    return FutureBuilder<Uint8List>(
      future: downloadProfilePhoto(path),
      builder: (context, snapshot) {
        if (snapshot.hasData) {
          return CircleAvatar(
            radius: radius,
            backgroundColor: blue,
            backgroundImage: MemoryImage(snapshot.data!),
          );
        }

        return CircleAvatar(
          radius: radius,
          backgroundColor: blue,
          child: snapshot.hasError
              ? const Icon(Icons.person, color: Colors.white)
              : const SizedBox(
                  width: 18,
                  height: 18,
                  child: CircularProgressIndicator(
                    color: Colors.white,
                    strokeWidth: 2,
                  ),
                ),
        );
      },
    );
  }
}

class DuoChatApp extends StatelessWidget {
  const DuoChatApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      debugShowCheckedModeBanner: false,
      scaffoldMessengerKey: messengerKey,
      title: 'DuoChat',
      theme: ThemeData(
        useMaterial3: true,
        scaffoldBackgroundColor: pale,
        colorScheme: ColorScheme.fromSeed(seedColor: blue),
      ),
      home: const WelcomePage(),
    );
  }
}

// =====================================================
// CONNEXION ET INSCRIPTION
// =====================================================

class WelcomePage extends StatefulWidget {
  const WelcomePage({super.key});

  @override
  State<WelcomePage> createState() => _WelcomePageState();
}

class _WelcomePageState extends State<WelcomePage> {
  bool isRegister = true;
  bool hidePassword = true;
  bool loading = false;

  final nameController = TextEditingController();
  final emailController = TextEditingController();
  final passwordController = TextEditingController();

  void showMessage(String text) {
    messengerKey.currentState?.showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  @override
  void dispose() {
    nameController.dispose();
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  Future<void> authenticate() async {
    final name = nameController.text.trim();
    final email = emailController.text.trim();
    final password = passwordController.text;

    if (isRegister && name.isEmpty) {
      showMessage('Entre ton nom.');
      return;
    }

    if (email.isEmpty || !email.contains('@')) {
      showMessage('Entre une adresse e-mail valide.');
      return;
    }

    if (password.length < 6) {
      showMessage('Le mot de passe doit contenir au moins 6 caractères.');
      return;
    }

    setState(() => loading = true);

    try {
      UserCredential credential;

      if (isRegister) {
        credential =
            await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: email,
          password: password,
        );

        await credential.user?.updateDisplayName(name);

        await FirebaseFirestore.instance
            .collection('users')
            .doc(credential.user!.uid)
            .set({
          'name': name,
          'email': email,
          'photoPath': '',
          'isOnline': false,
          'createdAt': FieldValue.serverTimestamp(),
        });
      } else {
        credential =
            await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: email,
          password: password,
        );

        final user = credential.user!;

        await FirebaseFirestore.instance
            .collection('users')
            .doc(user.uid)
            .set({
          'name': user.displayName ?? 'Utilisateur',
          'email': user.email ?? email,
        }, SetOptions(merge: true));
      }

      final user = FirebaseAuth.instance.currentUser;

      if (user != null) {
        await user.getIdToken(true);
        await registerNotifications(user.uid);
      }

      if (!mounted) return;

      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const HomePage()),
      );
    } on FirebaseAuthException catch (e) {
      showMessage(e.message ?? 'Erreur de connexion.');
    } catch (e) {
      showMessage('Erreur : $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(24),
            child: Column(
              children: [
                const Icon(
                  Icons.chat_bubble_rounded,
                  color: navy,
                  size: 75,
                ),
                const SizedBox(height: 15),
                const Text(
                  'DuoChat',
                  style: TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.bold,
                    color: navy,
                  ),
                ),
                const SizedBox(height: 25),
                if (isRegister)
                  TextField(
                    controller: nameController,
                    decoration: const InputDecoration(
                      labelText: 'Votre nom',
                      prefixIcon: Icon(Icons.person),
                    ),
                  ),
                if (isRegister) const SizedBox(height: 15),
                TextField(
                  controller: emailController,
                  keyboardType: TextInputType.emailAddress,
                  decoration: const InputDecoration(
                    labelText: 'Adresse e-mail',
                    prefixIcon: Icon(Icons.email),
                  ),
                ),
                const SizedBox(height: 15),
                TextField(
                  controller: passwordController,
                  obscureText: hidePassword,
                  decoration: InputDecoration(
                    labelText: 'Mot de passe',
                    prefixIcon: const Icon(Icons.lock),
                    suffixIcon: IconButton(
                      onPressed: () {
                        setState(() => hidePassword = !hidePassword);
                      },
                      icon: Icon(
                        hidePassword
                            ? Icons.visibility_off
                            : Icons.visibility,
                      ),
                    ),
                  ),
                ),
                const SizedBox(height: 25),
                SizedBox(
                  width: double.infinity,
                  height: 52,
                  child: ElevatedButton(
                    onPressed: loading ? null : authenticate,
                    child: loading
                        ? const CircularProgressIndicator()
                        : Text(
                            isRegister
                                ? 'Créer mon compte'
                                : 'Se connecter',
                          ),
                  ),
                ),
                TextButton(
                  onPressed: loading
                      ? null
                      : () {
                          setState(() => isRegister = !isRegister);
                        },
                  child: Text(
                    isRegister
                        ? 'Déjà inscrit ? Se connecter'
                        : 'Créer un compte',
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

// =====================================================
// ACCUEIL ET UTILISATEURS
// =====================================================

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final searchController = TextEditingController();
  final imagePicker = ImagePicker();

  String search = '';
  bool uploadingPhoto = false;

  void showMessage(String text) {
    messengerKey.currentState?.showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  Future<void> chooseProfilePhoto() async {
    if (uploadingPhoto) return;

    try {
      final picked = await imagePicker.pickImage(
        source: ImageSource.gallery,
        imageQuality: 75,
        maxWidth: 900,
        maxHeight: 900,
      );

      if (picked == null) return;

      final user = FirebaseAuth.instance.currentUser;
      if (user == null) return;

      setState(() => uploadingPhoto = true);

      await user.getIdToken(true);

      final extension =
          picked.name.contains('.') ? picked.name.split('.').last : 'jpg';

      final storagePath =
          '${user.uid}/${DateTime.now().millisecondsSinceEpoch}.$extension';

      final contentType = extension.toLowerCase() == 'png'
          ? 'image/png'
          : 'image/jpeg';

      await Supabase.instance.client.storage
          .from(profileBucket)
          .upload(
            storagePath,
            File(picked.path),
            fileOptions: FileOptions(contentType: contentType),
          );

      await FirebaseFirestore.instance
          .collection('users')
          .doc(user.uid)
          .set({
        'photoPath': storagePath,
        'photoUpdatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      profileImageCache.remove(storagePath);

      showMessage('Photo de profil mise à jour !');
    } catch (e) {
      showMessage('Erreur photo : $e');
    } finally {
      if (mounted) {
        setState(() => uploadingPhoto = false);
      }
    }
  }

  Future<void> logout() async {
    await FirebaseAuth.instance.signOut();
    profileImageCache.clear();

    if (!mounted) return;

    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const WelcomePage()),
      (_) => false,
    );
  }

  @override
  void dispose() {
    searchController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentUser = FirebaseAuth.instance.currentUser;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: navy,
        foregroundColor: Colors.white,
        title: const Text('DuoChat'),
        actions: [
          if (currentUser != null)
            StreamBuilder<DocumentSnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('users')
                  .doc(currentUser.uid)
                  .snapshots(),
              builder: (context, snapshot) {
                final data = snapshot.data?.data() ?? {};

                return GestureDetector(
                  onTap: chooseProfilePhoto,
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 8),
                    child: Stack(
                      alignment: Alignment.bottomRight,
                      children: [
                        ProfileAvatar(
                          photoPath: data['photoPath']?.toString(),
                          name: (data['name'] ?? 'Moi').toString(),
                          radius: 21,
                        ),
                        const CircleAvatar(
                          radius: 9,
                          backgroundColor: Colors.white,
                          child: Icon(
                            Icons.camera_alt,
                            size: 12,
                            color: blue,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          if (uploadingPhoto)
            const Padding(
              padding: EdgeInsets.all(10),
              child: SizedBox(
                width: 20,
                height: 20,
                child: CircularProgressIndicator(
                  color: Colors.white,
                  strokeWidth: 2,
                ),
              ),
            ),
          IconButton(
            onPressed: logout,
            icon: const Icon(Icons.logout),
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(15),
            child: TextField(
              controller: searchController,
              onChanged: (value) {
                setState(() => search = value.toLowerCase().trim());
              },
              decoration: const InputDecoration(
                hintText: 'Rechercher un utilisateur...',
                prefixIcon: Icon(Icons.search),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.all(12),
            child: Align(
              alignment: Alignment.centerLeft,
              child: Text(
                'Utilisateurs DuoChat',
                style: TextStyle(
                  fontSize: 21,
                  fontWeight: FontWeight.bold,
                  color: navy,
                ),
              ),
            ),
          ),
          Expanded(
            child: StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
              stream: FirebaseFirestore.instance
                  .collection('users')
                  .snapshots(),
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(
                    child: Text('Erreur de chargement.'),
                  );
                }

                if (!snapshot.hasData) {
                  return const Center(
                    child: CircularProgressIndicator(),
                  );
                }

                final users = snapshot.data!.docs.where((doc) {
                  if (doc.id == currentUser?.uid) return false;

                  final name =
                      (doc.data()['name'] ?? '').toString().toLowerCase();

                  return name.contains(search);
                }).toList();

                if (users.isEmpty) {
                  return const Center(
                    child: Text('Aucun utilisateur trouvé.'),
                  );
                }

                return ListView.builder(
                  itemCount: users.length,
                  itemBuilder: (context, index) {
                    final user = users[index].data();
                    final name =
                        (user['name'] ?? 'Utilisateur').toString();

                    return Card(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 5,
                      ),
                      child: ListTile(
                        leading: ProfileAvatar(
                          photoPath: user['photoPath']?.toString(),
                          name: name,
                          radius: 27,
                        ),
                        title: Text(name),
                        subtitle: const Text('Membre DuoChat'),
                        trailing: const Icon(
                          Icons.chat_bubble_outline,
                          color: blue,
                        ),
                        onTap: () {
                          Navigator.push(
                            context,
                            MaterialPageRoute(
                              builder: (_) => ChatPage(
                                receiverId: users[index].id,
                                receiverName: name,
                                receiverPhotoPath:
                                    user['photoPath']?.toString(),
                              ),
                            ),
                          );
                        },
                      ),
                    );
                  },
                );
              },
            ),
          ),
        ],
      ),
    );
  }
}

// =====================================================
// DISCUSSION
// =====================================================

class ChatPage extends StatefulWidget {
  final String receiverId;
  final String receiverName;
  final String? receiverPhotoPath;

  const ChatPage({
    super.key,
    required this.receiverId,
    required this.receiverName,
    this.receiverPhotoPath,
  });

  @override
  State<ChatPage> createState() => _ChatPageState();
}

class _ChatPageState extends State<ChatPage> {
  final messageController = TextEditingController();
  final recorder = AudioRecorder();
  final player = AudioPlayer();

  late final DocumentReference<Map<String, dynamic>> chatRef;

  bool chatReady = false;
  bool sending = false;
  bool recording = false;
  bool finalizingRecording = false;

  String? recordedPath;
  int recordedDuration = 0;
  int liveRecordingSeconds = 0;

  String? playingAudioId;
  int playbackGeneration = 0;

  final Stopwatch stopwatch = Stopwatch();
  Timer? recordingTimer;

  // Empêche de lancer plusieurs fois la mise à jour du même message.
  final Set<String> updatingReceipts = {};

  @override
  void initState() {
    super.initState();

    final uid = FirebaseAuth.instance.currentUser!.uid;
    final participants = [uid, widget.receiverId]..sort();

    chatRef = FirebaseFirestore.instance
        .collection('chats')
        .doc(participants.join('_'));

    prepareChat(participants);

    player.onPlayerComplete.listen((_) {
      if (mounted) {
        setState(() => playingAudioId = null);
      }
    });
  }

  void showMessage(String text) {
    messengerKey.currentState?.showSnackBar(
      SnackBar(content: Text(text)),
    );
  }

  Future<void> prepareChat(List<String> participants) async {
    try {
      await chatRef.set({
        'participants': participants,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      if (mounted) setState(() => chatReady = true);
    } catch (e) {
      showMessage('Erreur de discussion : $e');
    }
  }

  // =====================================================
  // CONFIRMATIONS DE LIVRAISON ET DE LECTURE
  // =====================================================

  Future<void> markMessageAsRead(
    QueryDocumentSnapshot<Map<String, dynamic>> messageDoc,
  ) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    final data = messageDoc.data();

    // On ne modifie que les messages reçus.
    if (data['receiverId'] != user.uid) return;

    // Les messages supprimés ne sont pas concernés.
    if (data['isDeletedForEveryone'] == true) return;

    final deletedFor = data['deletedFor'] is List
        ? List<String>.from(data['deletedFor'])
        : <String>[];

    if (deletedFor.contains(user.uid)) return;

    final deliveredAt = data['deliveredAt'];
    final readAt = data['readAt'];

    if (deliveredAt != null && readAt != null) return;

    if (!updatingReceipts.add(messageDoc.id)) return;

    try {
      final ref = messageDoc.reference;

      // Première mise à jour : message livré.
      if (deliveredAt == null) {
        await ref.update({
          'deliveredAt': FieldValue.serverTimestamp(),
        });
      }

      // Deuxième mise à jour : message lu.
      if (readAt == null) {
        await ref.update({
          'readAt': FieldValue.serverTimestamp(),
        });
      }
    } catch (e) {
      debugPrint('Erreur confirmation message : $e');
    } finally {
      updatingReceipts.remove(messageDoc.id);
    }
  }

  void markReceivedMessagesAsRead(
    List<QueryDocumentSnapshot<Map<String, dynamic>>> messages,
  ) {
    for (final message in messages) {
      final data = message.data();

      if (data['receiverId'] == FirebaseAuth.instance.currentUser?.uid) {
        markMessageAsRead(message);
      }
    }
  }

  // Icônes affichées uniquement sur les messages envoyés.
  
Widget buildMessageStatus(Map<String, dynamic> data) {
  final readAt = data['readAt'];
  final deliveredAt = data['deliveredAt'];

  // Deux coches bleues : message lu.
  if (readAt != null) {
    return const Icon(
      Icons.done_all,
      size: 18,
      color: Color(0xFF4FC3F7),
    );
  }

  // Deux coches grises : message livré.
  if (deliveredAt != null) {
    return const Icon(
      Icons.done_all,
      size: 18,
      color: Color(0xFFBDBDBD),
    );
  }

  // Une coche blanche : message envoyé.
  return const Icon(
    Icons.check,
    size: 18,
    color: Colors.white70,
  );
}


  Future<void> sendText() async {
    final text = messageController.text.trim();
    final user = FirebaseAuth.instance.currentUser;

    if (text.isEmpty || user == null || sending || !chatReady) return;

    setState(() => sending = true);
    messageController.clear();

    try {
      await chatRef.collection('messages').add({
        'text': text,
        'senderId': user.uid,
        'receiverId': widget.receiverId,
        'type': 'text',
        'deliveredAt': null,
        'readAt': null,
        'createdAt': FieldValue.serverTimestamp(),
      });

      await chatRef.set({
        'lastMessage': text,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      messageController.text = text;
      showMessage('Envoi impossible : $e');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> startRecording() async {
    if (sending || finalizingRecording || !chatReady) return;

    try {
      final permission = await recorder.hasPermission();

      if (!permission) {
        showMessage('Autorise le microphone.');
        return;
      }

      final path =
          '${Directory.systemTemp.path}/duochat_${DateTime.now().millisecondsSinceEpoch}.m4a';

      await recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: path,
      );

      stopwatch
        ..reset()
        ..start();

      recordingTimer?.cancel();
      liveRecordingSeconds = 0;

      if (mounted) {
        setState(() {
          recording = true;
          recordedPath = null;
          recordedDuration = 0;
        });
      }

      recordingTimer = Timer.periodic(
        const Duration(seconds: 1),
        (_) {
          if (mounted && recording) {
            setState(() {
              liveRecordingSeconds = stopwatch.elapsed.inSeconds;
            });
          }
        },
      );
    } catch (e) {
      showMessage('Erreur microphone : $e');
    }
  }

  Future<void> stopRecording() async {
    try {
      final path = await recorder.stop();
      stopwatch.stop();
      recordingTimer?.cancel();

      if (!mounted) return;

      setState(() {
        recording = false;
        recordedPath = path;
        recordedDuration = stopwatch.elapsedMilliseconds == 0
            ? 1
            : (stopwatch.elapsedMilliseconds / 1000).ceil();
      });

      if (path != null) {
        showMessage('Enregistrement terminé.');
      }
    } catch (e) {
      if (mounted) {
        setState(() => recording = false);
      }
      showMessage('Erreur : $e');
    }
  }

  Future<void> sendRecordingDirectly() async {
    if (!recording || sending || finalizingRecording) return;

    setState(() {
      finalizingRecording = true;
    });

    try {
      final path = await recorder.stop();
      stopwatch.stop();
      recordingTimer?.cancel();

      if (path == null) {
        if (mounted) {
          setState(() => recording = false);
        }
        showMessage('Aucun enregistrement trouvé.');
        return;
      }

      if (mounted) {
        setState(() {
          recording = false;
          recordedPath = path;
          recordedDuration = stopwatch.elapsedMilliseconds == 0
              ? 1
              : (stopwatch.elapsedMilliseconds / 1000).ceil();
        });
      }

      await sendVoice();
    } catch (e) {
      if (mounted) {
        setState(() => recording = false);
      }
      showMessage('Erreur lors de l’envoi du vocal : $e');
    } finally {
      if (mounted) {
        setState(() => finalizingRecording = false);
      }
    }
  }

  Future<void> sendVoice() async {
    final user = FirebaseAuth.instance.currentUser;
    final path = recordedPath;

    if (user == null || path == null || sending || !chatReady) return;

    setState(() => sending = true);

    try {
      await user.getIdToken(true);

      final file = File(path);

      if (!await file.exists()) {
        throw Exception('Fichier audio introuvable.');
      }

      final storagePath =
          '${user.uid}/${widget.receiverId}/${DateTime.now().millisecondsSinceEpoch}.m4a';

      await Supabase.instance.client.storage
          .from(voiceBucket)
          .upload(
            storagePath,
            file,
            fileOptions: const FileOptions(
              contentType: 'audio/mp4',
            ),
          );

      await chatRef.collection('messages').add({
        'text': '',
        'senderId': user.uid,
        'receiverId': widget.receiverId,
        'type': 'audio',
        'audioPath': storagePath,
        'durationSeconds': recordedDuration < 1 ? 1 : recordedDuration,
        'deletedFor': [],
        'isDeletedForEveryone': false,
        'deliveredAt': null,
        'readAt': null,
        'createdAt': FieldValue.serverTimestamp(),
      });

      await chatRef.set({
        'lastMessage': 'Message vocal',
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      if (mounted) {
        setState(() {
          recordedPath = null;
          recordedDuration = 0;
        });

        showMessage('Message vocal envoyé !');
      }
    } catch (e) {
      showMessage('Erreur envoi vocal : $e');
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  // =====================================================
  // SUPPRESSION DES MESSAGES VOCAUX
  // =====================================================

  Future<void> deleteVoiceForMe(
    DocumentReference<Map<String, dynamic>> messageRef,
  ) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      await messageRef.update({
        'deletedFor': FieldValue.arrayUnion([user.uid]),
      });

      if (mounted) {
        showMessage('Message supprimé pour toi.');
      }
    } catch (e) {
      showMessage('Impossible de supprimer ce message : $e');
    }
  }

  Future<void> deleteVoiceForEveryone(
    DocumentReference<Map<String, dynamic>> messageRef,
  ) async {
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    try {
      await messageRef.update({
        'isDeletedForEveryone': true,
        'deletedAt': FieldValue.serverTimestamp(),
        'deletedBy': user.uid,
        'text': '',
        'audioPath': '',
      });

      if (mounted) {
        showMessage('Message supprimé pour tout le monde.');
      }
    } catch (e) {
      showMessage('Suppression impossible : $e');
    }
  }

  Future<void> showVoiceDeleteOptions({
    required DocumentReference<Map<String, dynamic>> messageRef,
    required bool isMe,
  }) async {
    if (!mounted) return;

    await showModalBottomSheet(
      context: context,
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(
          top: Radius.circular(20),
        ),
      ),
      builder: (sheetContext) {
        return SafeArea(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Padding(
                padding: EdgeInsets.all(16),
                child: Text(
                  'Options du message vocal',
                  style: TextStyle(
                    fontWeight: FontWeight.bold,
                    fontSize: 17,
                  ),
                ),
              ),
              ListTile(
                leading: const Icon(
                  Icons.delete_outline,
                  color: blue,
                ),
                title: const Text('Supprimer pour moi'),
                onTap: () {
                  Navigator.pop(sheetContext);
                  deleteVoiceForMe(messageRef);
                },
              ),
              if (isMe)
                ListTile(
                  leading: const Icon(
                    Icons.delete_forever,
                    color: Colors.red,
                  ),
                  title: const Text('Supprimer pour tout le monde'),
                  onTap: () {
                    Navigator.pop(sheetContext);
                    deleteVoiceForEveryone(messageRef);
                  },
                ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }

  // =====================================================
  // LECTURE AUDIO
  // =====================================================

  Future<void> stopPlayback() async {
    playbackGeneration++;

    try {
      await player.stop();
    } catch (e) {
      debugPrint('Erreur arrêt audio : $e');
    }

    if (mounted) {
      setState(() => playingAudioId = null);
    }
  }

  Future<void> playRemoteVoice(String storagePath) async {
    final playbackId = 'remote:$storagePath';

    if (playingAudioId == playbackId) {
      await stopPlayback();
      return;
    }

    final requestId = ++playbackGeneration;

    try {
      await player.stop();

      if (!mounted || requestId != playbackGeneration) return;

      setState(() => playingAudioId = playbackId);

      final user = FirebaseAuth.instance.currentUser;

      if (user == null) {
        throw Exception('Utilisateur non connecté.');
      }

      await user.getIdToken(true);

      final bytes = await Supabase.instance.client.storage
          .from(voiceBucket)
          .download(storagePath);

      if (!mounted || requestId != playbackGeneration) return;

      final localPath =
          '${Directory.systemTemp.path}/duochat_received_${DateTime.now().microsecondsSinceEpoch}.m4a';

      final file = File(localPath);
      await file.writeAsBytes(bytes, flush: true);

      if (!mounted || requestId != playbackGeneration) return;

      await player.play(DeviceFileSource(localPath));
    } catch (e) {
      if (mounted && requestId == playbackGeneration) {
        setState(() => playingAudioId = null);
        showMessage('Lecture impossible : $e');
      }
    }
  }

  Future<void> playLocalVoice() async {
    final path = recordedPath;
    if (path == null) return;

    final playbackId = 'local:$path';

    if (playingAudioId == playbackId) {
      await stopPlayback();
      return;
    }

    final requestId = ++playbackGeneration;

    try {
      await player.stop();

      if (!mounted || requestId != playbackGeneration) return;

      setState(() => playingAudioId = playbackId);

      await player.play(DeviceFileSource(path));
    } catch (e) {
      if (mounted && requestId == playbackGeneration) {
        setState(() => playingAudioId = null);
        showMessage('Lecture impossible : $e');
      }
    }
  }

  @override
  void dispose() {
    playbackGeneration++;
    recordingTimer?.cancel();
    messageController.dispose();
    recorder.dispose();
    player.dispose();
    super.dispose();
  }

  // =====================================================
  // AFFICHAGE DE LA DISCUSSION
  // =====================================================

  @override
  Widget build(BuildContext context) {
    final currentId = FirebaseAuth.instance.currentUser!.uid;

    return Scaffold(
      appBar: AppBar(
        backgroundColor: navy,
        foregroundColor: Colors.white,
        title: Row(
          children: [
            ProfileAvatar(
              photoPath: widget.receiverPhotoPath,
              name: widget.receiverName,
              radius: 19,
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                widget.receiverName,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ],
        ),
      ),
      body: Column(
        children: [
          Expanded(
            child: !chatReady
                ? const Center(child: CircularProgressIndicator())
                : StreamBuilder<QuerySnapshot<Map<String, dynamic>>>(
                    stream: chatRef
                        .collection('messages')
                        .orderBy('createdAt', descending: true)
                        .snapshots(),
                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return const Center(
                          child: Text('Erreur de chargement des messages.'),
                        );
                      }

                      if (!snapshot.hasData) {
                        return const Center(
                          child: CircularProgressIndicator(),
                        );
                      }

                      final messages = snapshot.data!.docs;

                      // Marquer comme livrés et lus les messages reçus
                      // lorsque cette discussion est ouverte.
                      markReceivedMessagesAsRead(messages);

                      if (messages.isEmpty) {
                        return const Center(
                          child: Text('Commencez votre conversation !'),
                        );
                      }

                      return ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.all(12),
                        itemCount: messages.length,
                        itemBuilder: (context, index) {
                          final messageDoc = messages[index];
                          final data = messageDoc.data();

                          final isMe = data['senderId'] == currentId;
                          final type = data['type'] ?? 'text';
                          final text = (data['text'] ?? '').toString();
                          final audioPath =
                              (data['audioPath'] ?? '').toString();

                          final deletedFor = data['deletedFor'] is List
                              ? List<String>.from(data['deletedFor'])
                              : <String>[];

                          final deletedForEveryone =
                              data['isDeletedForEveryone'] == true;

                          if (deletedFor.contains(currentId) ||
                              deletedForEveryone) {
                            return const SizedBox.shrink();
                          }

                          final duration =
                              (data['durationSeconds'] as num?)?.toInt() ?? 1;

                          final timestamp = data['createdAt'];
                          String time = '';

                          if (timestamp is Timestamp) {
                            final date = timestamp.toDate();
                            time =
                                '${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}';
                          }

                          final playbackId = 'remote:$audioPath';
                          final isThisAudioPlaying =
                              playingAudioId == playbackId;

                          return Align(
                            alignment: isMe
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: GestureDetector(
                              onLongPress: type == 'audio'
                                  ? () {
                                      showVoiceDeleteOptions(
                                        messageRef: messageDoc.reference,
                                        isMe: isMe,
                                      );
                                    }
                                  : null,
                              child: Container(
                                margin: const EdgeInsets.symmetric(vertical: 5),
                                padding: const EdgeInsets.all(12),
                                decoration: BoxDecoration(
                                  color: isMe ? blue : Colors.white,
                                  borderRadius: BorderRadius.circular(16),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    if (type == 'audio' &&
                                        audioPath.isNotEmpty)
                                      Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          IconButton(
                                            onPressed: () {
                                              playRemoteVoice(audioPath);
                                            },
                                            icon: Icon(
                                              isThisAudioPlaying
                                                  ? Icons.stop_circle
                                                  : Icons.play_circle_fill,
                                              color:
                                                  isMe ? Colors.white : blue,
                                              size: 32,
                                            ),
                                          ),
                                          Text(
                                            'Message vocal ${duration < 1 ? 1 : duration}s',
                                            style: TextStyle(
                                              color:
                                                  isMe ? Colors.white : navy,
                                            ),
                                          ),
                                        ],
                                      )
                                    else
                                      Text(
                                        text,
                                        style: TextStyle(
                                          color: isMe ? Colors.white : navy,
                                          fontSize: 16,
                                        ),
                                      ),
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          time,
                                          style: TextStyle(
                                            color: isMe
                                                ? Colors.white70
                                                : Colors.grey,
                                            fontSize: 11,
                                          ),
                                        ),
                                        if (isMe) ...[
                                          const SizedBox(width: 4),
                                          buildMessageStatus(data),
                                        ],
                                      ],
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          );
                        },
                      );
                    },
                  ),
          ),

          if (recordedPath != null)
            Container(
              margin: const EdgeInsets.all(8),
              padding: const EdgeInsets.all(8),
              decoration: BoxDecoration(
                color: pale,
                borderRadius: BorderRadius.circular(14),
              ),
              child: Row(
                children: [
                  const Expanded(
                    child: Text('Mon enregistrement vocal'),
                  ),
                  IconButton(
                    onPressed: playLocalVoice,
                    icon: Icon(
                      playingAudioId == 'local:$recordedPath'
                          ? Icons.stop
                          : Icons.play_arrow,
                      color: blue,
                    ),
                  ),
                  IconButton(
                    onPressed: sending ? null : sendVoice,
                    icon: sending
                        ? const CircularProgressIndicator()
                        : const Icon(Icons.send, color: blue),
                  ),
                  IconButton(
                    onPressed: () async {
                      if (playingAudioId == 'local:$recordedPath') {
                        await stopPlayback();
                      }

                      if (mounted) {
                        setState(() {
                          recordedPath = null;
                          recordedDuration = 0;
                        });
                      }
                    },
                    icon: const Icon(
                      Icons.delete_outline,
                      color: Colors.red,
                    ),
                  ),
                ],
              ),
            ),

          Container(
            color: Colors.white,
            padding: const EdgeInsets.symmetric(
              horizontal: 8,
              vertical: 10,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (recording)
                  Padding(
                    padding: const EdgeInsets.only(
                      bottom: 8,
                      left: 12,
                      right: 12,
                    ),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.circle,
                          color: Colors.red,
                          size: 12,
                        ),
                        const SizedBox(width: 8),
                        const Text(
                          'Enregistrement en cours...',
                          style: TextStyle(
                            color: Colors.red,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                        const Spacer(),
                        Text(
                          '${(liveRecordingSeconds ~/ 60).toString().padLeft(2, '0')}:${(liveRecordingSeconds % 60).toString().padLeft(2, '0')}',
                          style: const TextStyle(
                            color: navy,
                            fontWeight: FontWeight.bold,
                          ),
                        ),
                      ],
                    ),
                  ),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: messageController,
                        enabled: !recording && !finalizingRecording,
                        minLines: 1,
                        maxLines: 4,
                        textInputAction: TextInputAction.send,
                        onSubmitted: (_) => sendText(),
                        decoration: InputDecoration(
                          hintText: recording
                              ? 'Enregistrement en cours...'
                              : 'Écrire un message...',
                          border: InputBorder.none,
                          contentPadding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 10,
                          ),
                        ),
                      ),
                    ),
                    IconButton(
                      onPressed: sending || recording || !chatReady
                          ? null
                          : sendText,
                      icon: sending
                          ? const SizedBox(
                              width: 22,
                              height: 22,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                              ),
                            )
                          : const Icon(
                              Icons.send,
                              color: blue,
                              size: 30,
                            ),
                    ),
                    IconButton(
                      onPressed: sending || finalizingRecording
                          ? null
                          : recording
                              ? sendRecordingDirectly
                              : startRecording,
                      icon: Icon(
                        recording
                            ? Icons.stop_circle
                            : Icons.mic,
                        color: recording ? Colors.red : blue,
                        size: 32,
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
