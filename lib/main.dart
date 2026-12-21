import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_auth/firebase_auth.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:record/record.dart';
import 'package:audioplayers/audioplayers.dart';

import 'firebase_options.dart';

final GlobalKey<ScaffoldMessengerState> messengerKey =
    GlobalKey<ScaffoldMessengerState>();

const navy = Color(0xFF102E50);
const blue = Color(0xFF1769AA);
const pale = Color(0xFFEAF2FB);

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  await Firebase.initializeApp(
    options: DefaultFirebaseOptions.currentPlatform,
  );

  FirebaseMessaging.onMessage.listen((RemoteMessage message) {
    final title = message.notification?.title ?? 'DuoChat';
    final body = message.notification?.body ?? '';
    if (body.isNotEmpty) {
      messengerKey.currentState?.showSnackBar(
        SnackBar(
          duration: const Duration(seconds: 5),
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(title,
                  style: const TextStyle(fontWeight: FontWeight.bold)),
              Text(body),
            ],
          ),
        ),
      );
    }
  });

  FirebaseMessaging.onMessageOpenedApp.listen((message) {
    debugPrint('Notification ouverte : ${message.data}');
  });

  runApp(const DuoChatApp());
}

Future<void> registerNotifications(String uid) async {
  try {
    final messaging = FirebaseMessaging.instance;
    final settings = await messaging.requestPermission(
      alert: true,
      badge: true,
      sound: true,
    );
    if (settings.authorizationStatus == AuthorizationStatus.denied) {
      debugPrint('Notifications refusées.');
      return;
    }

    final token = await messaging.getToken();
    if (token == null) {
      debugPrint('Aucun jeton FCM disponible.');
      return;
    }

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

  @override
  void dispose() {
    nameController.dispose();
    emailController.dispose();
    passwordController.dispose();
    super.dispose();
  }

  void showMessage(String message) {
    messengerKey.currentState?.showSnackBar(
      SnackBar(content: Text(message)),
    );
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
        credential = await FirebaseAuth.instance.createUserWithEmailAndPassword(
          email: email,
          password: password,
        );
        await credential.user?.updateDisplayName(name);
        final uid = credential.user!.uid;
        await FirebaseFirestore.instance.collection('users').doc(uid).set({
          'name': name,
          'email': email,
          'photoUrl': '',
          'isOnline': false,
          'createdAt': FieldValue.serverTimestamp(),
        });
      } else {
        credential = await FirebaseAuth.instance.signInWithEmailAndPassword(
          email: email,
          password: password,
        );
        final user = credential.user!;
        await FirebaseFirestore.instance.collection('users').doc(user.uid).set({
          'name': user.displayName ?? 'Utilisateur',
          'email': user.email ?? email,
          'photoUrl': '',
        }, SetOptions(merge: true));
      }

      final connectedUser = FirebaseAuth.instance.currentUser;
      if (connectedUser != null) {
        await registerNotifications(connectedUser.uid);
      }
      if (!mounted) return;
      Navigator.pushReplacement(
        context,
        MaterialPageRoute(builder: (_) => const HomePage()),
      );
    } on FirebaseAuthException catch (e) {
      String message;
      switch (e.code) {
        case 'email-already-in-use':
          message = 'Cette adresse possède déjà un compte.';
          break;
        case 'invalid-email':
          message = 'Adresse e-mail invalide.';
          break;
        case 'weak-password':
          message = 'Choisis un mot de passe plus sécurisé.';
          break;
        case 'user-not-found':
        case 'invalid-credential':
        case 'wrong-password':
          message = 'E-mail ou mot de passe incorrect.';
          break;
        case 'network-request-failed':
          message = 'Vérifie ta connexion Internet.';
          break;
        default:
          message = e.message ?? 'Une erreur est survenue.';
      }
      if (mounted) showMessage(message);
    } catch (e) {
      if (mounted) showMessage('Erreur Firebase : $e');
    } finally {
      if (mounted) setState(() => loading = false);
    }
  }

  Widget buildField(
    TextEditingController controller,
    String hint,
    IconData icon, {
    TextInputType keyboardType = TextInputType.text,
  }) {
    return TextField(
      controller: controller,
      keyboardType: keyboardType,
      decoration: InputDecoration(
        hintText: hint,
        prefixIcon: Icon(icon),
        border: OutlineInputBorder(
          borderRadius: BorderRadius.circular(14),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: SingleChildScrollView(
            padding: const EdgeInsets.all(25),
            child: Column(
              children: [
                const SizedBox(height: 25),
                Container(
                  height: 90,
                  width: 90,
                  decoration: BoxDecoration(
                    color: navy,
                    borderRadius: BorderRadius.circular(28),
                  ),
                  child: const Icon(
                    Icons.chat_bubble_rounded,
                    color: Colors.white,
                    size: 48,
                  ),
                ),
                const SizedBox(height: 20),
                const Text(
                  'DuoChat',
                  style: TextStyle(
                    fontSize: 34,
                    fontWeight: FontWeight.bold,
                    color: navy,
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Restez proches, où que vous soyez.',
                  style: TextStyle(color: Colors.blueGrey),
                ),
                const SizedBox(height: 35),
                Container(
                  padding: const EdgeInsets.all(23),
                  decoration: BoxDecoration(
                    color: Colors.white,
                    borderRadius: BorderRadius.circular(25),
                    boxShadow: [
                      BoxShadow(
                        color: navy.withOpacity(0.08),
                        blurRadius: 20,
                        offset: const Offset(0, 8),
                      ),
                    ],
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        isRegister ? 'Créer un compte' : 'Bienvenue !',
                        style: const TextStyle(
                          fontSize: 23,
                          fontWeight: FontWeight.bold,
                          color: navy,
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        isRegister
                            ? 'Rejoignez DuoChat gratuitement.'
                            : 'Connectez-vous à votre compte.',
                        style: const TextStyle(color: Colors.grey),
                      ),
                      const SizedBox(height: 25),
                      if (isRegister) ...[
                        buildField(
                          nameController,
                          'Votre nom',
                          Icons.person_outline,
                        ),
                        const SizedBox(height: 16),
                      ],
                      buildField(
                        emailController,
                        'Adresse e-mail',
                        Icons.email_outlined,
                        keyboardType: TextInputType.emailAddress,
                      ),
                      const SizedBox(height: 16),
                      TextField(
                        controller: passwordController,
                        obscureText: hidePassword,
                        decoration: InputDecoration(
                          hintText: 'Mot de passe',
                          prefixIcon: const Icon(Icons.lock_outline),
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
                          border: OutlineInputBorder(
                            borderRadius: BorderRadius.circular(14),
                          ),
                        ),
                      ),
                      const SizedBox(height: 25),
                      SizedBox(
                        height: 54,
                        child: ElevatedButton(
                          style: ElevatedButton.styleFrom(
                            backgroundColor: blue,
                            foregroundColor: Colors.white,
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                          onPressed: loading ? null : authenticate,
                          child: loading
                              ? const CircularProgressIndicator(
                                  color: Colors.white,
                                )
                              : Text(
                                  isRegister
                                      ? 'Créer mon compte'
                                      : 'Se connecter',
                                  style: const TextStyle(
                                    fontSize: 16,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                        ),
                      ),
                      const SizedBox(height: 18),
                      TextButton(
                        onPressed: loading
                            ? null
                            : () {
                                setState(() => isRegister = !isRegister);
                              },
                        child: Text(
                          isRegister
                              ? 'Déjà inscrit ? Se connecter'
                              : 'Pas encore de compte ? S’inscrire',
                          textAlign: TextAlign.center,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 25),
                const Text(
                  'DuoChat • Votre espace de communication',
                  textAlign: TextAlign.center,
                  style: TextStyle(color: Colors.blueGrey),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

class HomePage extends StatefulWidget {
  const HomePage({super.key});

  @override
  State<HomePage> createState() => _HomePageState();
}

class _HomePageState extends State<HomePage> {
  final searchController = TextEditingController();
  String search = '';
  StreamSubscription? chatsSubscription;
  final Map<String, StreamSubscription> messageSubscriptions = {};
  final Set<String> initializedChats = {};

  @override
  void initState() {
    super.initState();
    listenToIncomingMessages();
  }

  void listenToIncomingMessages() {
    final currentUser = FirebaseAuth.instance.currentUser;
    if (currentUser == null) return;

    chatsSubscription = FirebaseFirestore.instance
        .collection('chats')
        .where('participants', arrayContains: currentUser.uid)
        .snapshots()
        .listen((snapshot) {
      for (final chat in snapshot.docs) {
        if (messageSubscriptions.containsKey(chat.id)) continue;

        final subscription = chat.reference
            .collection('messages')
            .where('receiverId', isEqualTo: currentUser.uid)
            .snapshots()
            .listen((messagesSnapshot) {
          if (!initializedChats.contains(chat.id)) {
            initializedChats.add(chat.id);
            return;
          }

          for (final change in messagesSnapshot.docChanges) {
            if (change.type != DocumentChangeType.added) continue;
            final Map<String, dynamic>? data = change.doc.data();
            if (data == null) continue;

            final senderId = (data['senderId'] ?? '').toString();
            final messageText = (data['text'] ?? '').toString();
            if (senderId.isEmpty ||
                senderId == currentUser.uid ||
                messageText.isEmpty) {
              continue;
            }
            showIncomingMessage(senderId, messageText);
          }
        }, onError: (error) {
          debugPrint('Erreur écoute messages : $error');
        });

        messageSubscriptions[chat.id] = subscription;
      }
    }, onError: (error) {
      debugPrint('Erreur écoute conversations : $error');
    });
  }

  Future<void> showIncomingMessage(
    String senderId,
    String messageText,
  ) async {
    try {
      final senderDoc = await FirebaseFirestore.instance
          .collection('users')
          .doc(senderId)
          .get();
      if (!mounted) return;
      final senderName = senderDoc.data()?['name'] ?? 'Utilisateur';

      messengerKey.currentState?.hideCurrentSnackBar();
      messengerKey.currentState?.showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          duration: const Duration(seconds: 5),
          backgroundColor: navy,
          content: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                'Nouveau message de $senderName',
                style: const TextStyle(
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              const SizedBox(height: 4),
              Text(
                messageText,
                style: const TextStyle(color: Colors.white),
              ),
            ],
          ),
        ),
      );
    } catch (e) {
      debugPrint('Erreur affichage notification : $e');
    }
  }

  @override
  void dispose() {
    searchController.dispose();
    chatsSubscription?.cancel();
    for (final subscription in messageSubscriptions.values) {
      subscription.cancel();
    }
    super.dispose();
  }

  Future<void> logout() async {
    await FirebaseAuth.instance.signOut();
    if (!mounted) return;
    Navigator.pushAndRemoveUntil(
      context,
      MaterialPageRoute(builder: (_) => const WelcomePage()),
      (route) => false,
    );
  }

  @override
  Widget build(BuildContext context) {
    final currentUser = FirebaseAuth.instance.currentUser;
    return Scaffold(
      appBar: AppBar(
        title: const Text('DuoChat'),
        backgroundColor: navy,
        foregroundColor: Colors.white,
        actions: [
          IconButton(
            icon: const Icon(Icons.logout),
            onPressed: logout,
          ),
        ],
      ),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(16),
            child: TextField(
              controller: searchController,
              onChanged: (value) {
                setState(() => search = value.trim().toLowerCase());
              },
              decoration: InputDecoration(
                hintText: 'Rechercher un utilisateur...',
                prefixIcon: const Icon(Icons.search),
                border: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(15),
                ),
              ),
            ),
          ),
          const Padding(
            padding: EdgeInsets.symmetric(horizontal: 16, vertical: 8),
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
                    child: Text('Erreur de chargement des utilisateurs.'),
                  );
                }
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }

                final users = snapshot.data!.docs.where((doc) {
                  if (doc.id == currentUser?.uid) return false;
                  final name = (doc.data()['name'] ?? '').toString();
                  return name.toLowerCase().contains(search);
                }).toList();

                if (users.isEmpty) {
                  return const Center(child: Text('Aucun utilisateur trouvé.'));
                }

                return ListView.builder(
                  itemCount: users.length,
                  itemBuilder: (context, index) {
                    final user = users[index].data();
                    final name = (user['name'] ?? 'Utilisateur').toString();
                    return Card(
                      margin: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 6,
                      ),
                      child: ListTile(
                        leading: CircleAvatar(
                          backgroundColor: blue,
                          child: Text(
                            name.isNotEmpty ? name[0].toUpperCase() : '?',
                            style: const TextStyle(
                              color: Colors.white,
                              fontWeight: FontWeight.bold,
                            ),
                          ),
                        ),
                        title: Text(
                          name,
                          style: const TextStyle(fontWeight: FontWeight.bold),
                        ),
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

class ChatPage extends StatefulWidget {
  final String receiverId;
  final String receiverName;

  const ChatPage({
    super.key,
    required this.receiverId,
    required this.receiverName,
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
  bool playing = false;
  String? recordedPath;

  @override
  void initState() {
    super.initState();
    final currentId = FirebaseAuth.instance.currentUser!.uid;
    final participants = [currentId, widget.receiverId]..sort();
    final chatId = participants.join('_');
    chatRef = FirebaseFirestore.instance.collection('chats').doc(chatId);
    prepareChat(participants);

    player.onPlayerComplete.listen((_) {
      if (mounted) setState(() => playing = false);
    });
  }

  Future<void> prepareChat(List<String> participants) async {
    try {
      await chatRef.set({
        'participants': participants,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
      if (mounted) setState(() => chatReady = true);
    } catch (e) {
      if (mounted) {
        messengerKey.currentState?.showSnackBar(
          SnackBar(content: Text('Erreur de discussion : $e')),
        );
      }
    }
  }

  Future<void> sendMessage() async {
    final text = messageController.text.trim();
    if (text.isEmpty || !chatReady || sending) return;
    final user = FirebaseAuth.instance.currentUser;
    if (user == null) return;

    setState(() => sending = true);
    messageController.clear();
    try {
      await chatRef.collection('messages').add({
        'text': text,
        'senderId': user.uid,
        'receiverId': widget.receiverId,
        'type': 'text',
        'createdAt': FieldValue.serverTimestamp(),
      });
      await chatRef.set({
        'lastMessage': text,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));
    } catch (e) {
      if (mounted) {
        messageController.text = text;
        messengerKey.currentState?.showSnackBar(
          SnackBar(content: Text('Envoi impossible : $e')),
        );
      }
    } finally {
      if (mounted) setState(() => sending = false);
    }
  }

  Future<void> startRecording() async {
    try {
      final permission = await recorder.hasPermission();
      if (!permission) {
        messengerKey.currentState?.showSnackBar(
          const SnackBar(
            content: Text('Autorise le microphone pour enregistrer.'),
          ),
        );
        return;
      }

      final path =
          '${Directory.systemTemp.path}/duochat_${DateTime.now().millisecondsSinceEpoch}.m4a';
      await recorder.start(
        const RecordConfig(encoder: AudioEncoder.aacLc),
        path: path,
      );

      if (mounted) {
        setState(() {
          recording = true;
          recordedPath = null;
        });
      }
    } catch (e) {
      if (mounted) {
        messengerKey.currentState?.showSnackBar(
          SnackBar(content: Text('Erreur microphone : $e')),
        );
      }
    }
  }

  Future<void> stopRecording() async {
    try {
      final path = await recorder.stop();
      if (!mounted) return;
      setState(() {
        recording = false;
        recordedPath = path;
      });
      if (path != null) {
        messengerKey.currentState?.showSnackBar(
          const SnackBar(content: Text('Enregistrement terminé !')),
        );
      }
    } catch (e) {
      if (mounted) {
        setState(() => recording = false);
        messengerKey.currentState?.showSnackBar(
          SnackBar(content: Text('Erreur : $e')),
        );
      }
    }
  }

  Future<void> playRecording() async {
    final path = recordedPath;
    if (path == null) return;
    try {
      setState(() => playing = true);
      await player.play(DeviceFileSource(path));
    } catch (e) {
      if (mounted) {
        setState(() => playing = false);
        messengerKey.currentState?.showSnackBar(
          SnackBar(content: Text('Lecture impossible : $e')),
        );
      }
    }
  }

  Future<void> stopPlayback() async {
    await player.stop();
    if (mounted) setState(() => playing = false);
  }

  @override
  void dispose() {
    messageController.dispose();
    recorder.dispose();
    player.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final currentId = FirebaseAuth.instance.currentUser!.uid;
    return Scaffold(
      appBar: AppBar(
        title: Text(widget.receiverName),
        backgroundColor: navy,
        foregroundColor: Colors.white,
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
                      if (snapshot.connectionState == ConnectionState.waiting) {
                        return const Center(child: CircularProgressIndicator());
                      }

                      final messages = snapshot.data!.docs;
                      if (messages.isEmpty) {
                        return const Center(
                          child: Text(
                            'Commencez votre conversation !',
                            style: TextStyle(
                              color: Colors.blueGrey,
                              fontSize: 16,
                            ),
                          ),
                        );
                      }

                      return ListView.builder(
                        reverse: true,
                        padding: const EdgeInsets.all(12),
                        itemCount: messages.length,
                        itemBuilder: (context, index) {
                          final data = messages[index].data();
                          final isMe = data['senderId'] == currentId;
                          final text = (data['text'] ?? '').toString();
                          final timestamp = data['createdAt'];
                          String time = '';
                          if (timestamp is Timestamp) {
                            final date = timestamp.toDate();
                            time =
                                '${date.hour.toString().padLeft(2, '0')}:'
                                '${date.minute.toString().padLeft(2, '0')}';
                          }

                          return Align(
                            alignment: isMe
                                ? Alignment.centerRight
                                : Alignment.centerLeft,
                            child: Container(
                              constraints: BoxConstraints(
                                maxWidth:
                                    MediaQuery.of(context).size.width * 0.75,
                              ),
                              margin: const EdgeInsets.symmetric(vertical: 5),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 15,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: isMe ? blue : Colors.white,
                                borderRadius: BorderRadius.circular(16),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    text,
                                    style: TextStyle(
                                      color: isMe ? Colors.white : navy,
                                      fontSize: 16,
                                    ),
                                  ),
                                  const SizedBox(height: 4),
                                  Text(
                                    time,
                                    style: TextStyle(
                                      color: isMe
                                          ? Colors.white70
                                          : Colors.grey,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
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
              margin: const EdgeInsets.fromLTRB(10, 0, 10, 8),
              padding: const EdgeInsets.all(10),
              decoration: BoxDecoration(
                color: pale,
                borderRadius: BorderRadius.circular(15),
              ),
              child: Row(
                children: [
                  const Expanded(child: Text('Mon enregistrement vocal')),
                  IconButton(
                    onPressed: playing ? stopPlayback : playRecording,
                    icon: Icon(
                      playing ? Icons.stop : Icons.play_arrow,
                      color: blue,
                    ),
                  ),
                  IconButton(
                    onPressed: () {
                      setState(() => recordedPath = null);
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
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
            color: Colors.white,
            child: Row(
              children: [
                IconButton(
                  onPressed: recording ? stopRecording : startRecording,
                  icon: Icon(
                    recording ? Icons.stop_circle : Icons.mic,
                    color: recording ? Colors.red : blue,
                    size: 30,
                  ),
                ),
                Expanded(
                  child: TextField(
                    controller: messageController,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => sendMessage(),
                    decoration: InputDecoration(
                      hintText: recording
                          ? 'Enregistrement en cours...'
                          : 'Écrire un message...',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(25),
                      ),
                      contentPadding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 12,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                CircleAvatar(
                  backgroundColor: blue,
                  child: IconButton(
                    onPressed: sending || !chatReady ? null : sendMessage,
                    icon: sending
                        ? const CircularProgressIndicator(color: Colors.white)
                        : const Icon(Icons.send, color: Colors.white),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
