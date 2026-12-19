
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

  late final DocumentReference<Map<String, dynamic>> chatRef;

  bool chatReady = false;
  bool sending = false;

  @override
  void initState() {
    super.initState();

    final currentId = FirebaseAuth.instance.currentUser!.uid;

    final participants = [
      currentId,
      widget.receiverId,
    ]..sort();

    final chatId = participants.join('_');

    chatRef = FirebaseFirestore.instance
        .collection('chats')
        .doc(chatId);

    prepareChat(participants);
  }

  Future<void> prepareChat(List<String> participants) async {
    try {
      await chatRef.set({
        'participants': participants,
        'updatedAt': FieldValue.serverTimestamp(),
      }, SetOptions(merge: true));

      if (mounted) {
        setState(() => chatReady = true);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Erreur : $e')),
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

        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('Envoi impossible : $e')),
        );
      }
    } finally {
      if (mounted) {
        setState(() => sending = false);
      }
    }
  }

  @override
  void dispose() {
    messageController.dispose();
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
                ? const Center(
                    child: CircularProgressIndicator(),
                  )
                : StreamBuilder<
                    QuerySnapshot<Map<String, dynamic>>>(
                    stream: chatRef
                        .collection('messages')
                        .orderBy(
                          'createdAt',
                          descending: true,
                        )
                        .snapshots(),

                    builder: (context, snapshot) {
                      if (snapshot.hasError) {
                        return const Center(
                          child: Text(
                            'Erreur de chargement des messages.',
                          ),
                        );
                      }

                      if (snapshot.connectionState ==
                          ConnectionState.waiting) {
                        return const Center(
                          child: CircularProgressIndicator(),
                        );
                      }

                      final messages =
                          snapshot.data!.docs;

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

                          final isMe =
                              data['senderId'] == currentId;

                          final text =
                              (data['text'] ?? '').toString();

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
                              margin: const EdgeInsets.symmetric(
                                vertical: 5,
                              ),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 15,
                                vertical: 10,
                              ),

                              decoration: BoxDecoration(
                                color: isMe
                                    ? blue
                                    : Colors.white,
                                borderRadius:
                                    BorderRadius.circular(16),
                              ),

                              child: Column(
                                crossAxisAlignment:
                                    CrossAxisAlignment.end,
                                children: [
                                  Text(
                                    text,
                                    style: TextStyle(
                                      color: isMe
                                          ? Colors.white
                                          : navy,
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

          Container(
            padding: const EdgeInsets.symmetric(
              horizontal: 10,
              vertical: 10,
            ),
            color: Colors.white,

            child: Row(
              children: [
                Expanded(
                  child: TextField(
                    controller: messageController,
                    minLines: 1,
                    maxLines: 4,
                    textInputAction: TextInputAction.send,
                    onSubmitted: (_) => sendMessage(),

                    decoration: InputDecoration(
                      hintText: 'Écrire un message...',
                      border: OutlineInputBorder(
                        borderRadius: BorderRadius.circular(25),
                      ),
                      contentPadding:
                          const EdgeInsets.symmetric(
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
                    onPressed:
                        sending || !chatReady
                            ? null
                            : sendMessage,

                    icon: sending
                        ? const CircularProgressIndicator(
                            color: Colors.white,
                          )
                        : const Icon(
                            Icons.send,
                            color: Colors.white,
                          ),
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
