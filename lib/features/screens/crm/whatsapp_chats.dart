import 'dart:convert';
import 'package:flutter/material.dart';
import 'package:cloud_firestore/cloud_firestore.dart';
import 'package:app_io/features/screens/crm/chat_detail.dart';
import 'package:http/http.dart' as http;

class WhatsAppChats extends StatefulWidget {
  const WhatsAppChats({Key? key}) : super(key: key);

  @override
  State<WhatsAppChats> createState() => _WhatsAppChatsState();
}

class _WhatsAppChatsState extends State<WhatsAppChats> {
  String? _selectedChatId;
  String? _selectedChatName;

  // Conjunto que guarda os IDs dos chats selecionados para exclusão
  final Set<String> _selectedChatIds = {};
  final TextEditingController _searchController = TextEditingController();
  String _searchTerm = '';

  bool get isDesktop => MediaQuery.of(context).size.width >= 1024;

  bool get _isSelectionMode => _selectedChatIds.isNotEmpty;

  @override
  void dispose() {
    _searchController.dispose();
    super.dispose();
  }

  Future<void> _deleteSelectedChats() async {
    final confirm = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Excluir chats'),
        content: const Text(
            'Deseja realmente excluir os chats selecionados? Isso excluirá todas as mensagens da conversa.'),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          TextButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Excluir'),
          ),
        ],
      ),
    );

    if (confirm == true) {
      for (final chatId in _selectedChatIds) {
        try {
          // Exclui o documento do chat na coleção 'whatsappChats'
          await FirebaseFirestore.instance
              .collection('whatsappChats')
              .doc(chatId)
              .delete();
        } catch (e) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text('Erro ao excluir o chat $chatId: $e')),
          );
        }
      }
      setState(() {
        _selectedChatIds.clear();
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final bool desktop = isDesktop;
    return Scaffold(
      backgroundColor: Theme.of(context).colorScheme.secondary,
      appBar: AppBar(
        // Se estiver no modo de seleção, exibe a seta para sair da seleção
        leading: _isSelectionMode
            ? IconButton(
                icon: const Icon(Icons.arrow_back),
                onPressed: () {
                  setState(() {
                    _selectedChatIds.clear();
                  });
                },
              )
            : null,
        title: _isSelectionMode
            ? Text(
                '${_selectedChatIds.length} selecionado(s)',
                style:
                    TextStyle(color: Theme.of(context).colorScheme.onSecondary),
              )
            : const Text('Chats'),
        backgroundColor: Theme.of(context).colorScheme.secondary,
        automaticallyImplyLeading: !_isSelectionMode,
        surfaceTintColor: Colors.transparent,
        actions: _isSelectionMode
            ? [
                IconButton(
                  icon: const Icon(Icons.delete),
                  onPressed: _deleteSelectedChats,
                ),
              ]
            : null,
      ),
      body:
          desktop ? _buildDesktopLayout(context) : _buildMobileLayout(context),
    );
  }

  Widget _buildDesktopLayout(BuildContext context) {
    return Row(
      children: [
        // Coluna esquerda: barra de pesquisa + lista de chats
        Container(
          width: 450,
          color: Theme.of(context).colorScheme.secondary,
          child: Column(
            spacing: 20,
            children: [
              _buildSearchBar(context),
              Expanded(child: _buildChatList(context, isDesktop: true)),
            ],
          ),
        ),
        // Coluna direita: detalhes do chat selecionado
        Expanded(
          child: _selectedChatId == null
              ? Center(
                  child: Text(
                    'Selecione um chat à esquerda',
                    style: TextStyle(
                        color: Theme.of(context).colorScheme.onSecondary),
                  ),
                )
              : ChatDetail(
                  chatId: _selectedChatId!,
                  chatName: _selectedChatName ?? '',
                  contactPhoto:
                      '', // Ajuste conforme sua lógica para obter a foto do contato
                ),
        ),
      ],
    );
  }

  Widget _buildMobileLayout(BuildContext context) {
    return Column(
      spacing: 10,
      children: [
        _buildSearchBar(context),
        Expanded(child: _buildChatList(context, isDesktop: false)),
      ],
    );
  }

  Widget _buildSearchBar(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 8),
      child: Row(
        children: [
          Expanded(
            child: TextField(
              controller: _searchController,
              style:
                  TextStyle(color: Theme.of(context).colorScheme.onSecondary),
              decoration: InputDecoration(
                hintText: 'Pesquisar ou começar nova conversa',
                hintStyle: TextStyle(
                  color: Theme.of(context)
                      .colorScheme
                      .onBackground
                      .withOpacity(0.5),
                ),
                border: InputBorder.none,
                prefixIcon: Icon(Icons.search, color: Theme.of(context).colorScheme.onBackground),
                fillColor: Theme.of(context).colorScheme.scrim,
                filled: true,
                hoverColor: Theme.of(context).colorScheme.scrim,
              ),
              onChanged: (value) {
                setState(() {
                  _searchTerm = value.trim().toLowerCase();
                });
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChatList(BuildContext context, {required bool isDesktop}) {
    return StreamBuilder<QuerySnapshot>(
      stream: FirebaseFirestore.instance
          .collection('whatsappChats')
          .orderBy('timestamp', descending: true)
          .snapshots(),
      builder: (context, snapshot) {
        if (!snapshot.hasData)
          return const Center(child: CircularProgressIndicator());
        final docs = snapshot.data!.docs;
        if (docs.isEmpty) return const Center(child: Text('Nenhum chat.'));
        final filteredDocs = docs.where((doc) {
          final data = doc.data() as Map<String, dynamic>;
          final name = data['name'] as String? ?? '';
          final chatId = data['chatId'] as String? ?? '';
          return (name + chatId).toLowerCase().contains(_searchTerm);
        }).toList();
        return ListView.builder(
          itemCount: filteredDocs.length,
          itemBuilder: (context, index) {
            final data = filteredDocs[index].data() as Map<String, dynamic>;
            final chatId = data['chatId'] as String? ?? '';
            final lastMessage = data['lastMessage'] as String? ?? '';
            final name = data['name'] as String? ?? chatId;
            String lastMessageTime = '';
            final lastMsgField = data['lastMessageTime'];
            if (lastMsgField is Timestamp) {
              final date = lastMsgField.toDate();
              lastMessageTime =
              "${date.hour.toString().padLeft(2, '0')}:${date.minute.toString().padLeft(2, '0')}";
            } else if (lastMsgField is String) {
              lastMessageTime = lastMsgField;
            }
            final unreadCount = data['unreadCount'] as int? ?? 0;
            final contactPhoto = data['contactPhoto'] as String?;
            return _buildChatItem(
              context,
              chatId: chatId,
              name: name,
              lastMessage: lastMessage,
              lastMessageTime: lastMessageTime,
              unreadCount: unreadCount,
              contactPhoto: contactPhoto,
              isDesktop: isDesktop,
              data: data,
            );
          },
        );
      },
    );
  }

  Widget _buildChatItem(
      BuildContext context, {
        required String chatId,
        required String name,
        required String lastMessage,
        required String lastMessageTime,
        required int unreadCount,
        required bool isDesktop,
        String? contactPhoto,
        required Map<String, dynamic> data,  // Novo parâmetro
      }) {
    final isSelected = _selectedChatIds.contains(chatId);

    // 1) Ler o campo "type" do documento usando o parâmetro 'data'
    final lastType = data['type'] as String? ?? 'text';

    // 2) Definir o texto e ícone a exibir com base no type
    String displayLastMessage = lastMessage;
    IconData? messageIcon;

    switch (lastType) {
      case 'image':
        displayLastMessage = 'Imagem';
        messageIcon = Icons.image;
        break;
      case 'audio':
        displayLastMessage = 'Áudio';
        messageIcon = Icons.mic;
        break;
      case 'video':
        displayLastMessage = 'Vídeo';
        messageIcon = Icons.videocam;
        break;
      case 'sticker':
        displayLastMessage = 'Figurinha';
        messageIcon = Icons.emoji_emotions;
        break;
      default:
        messageIcon = null;
        break;
    }

    return InkWell(
      onLongPress: () {
        setState(() {
          _selectedChatIds.add(chatId);
        });
      },
      onTap: () async {
        if (_isSelectionMode) {
          setState(() {
            if (isSelected) {
              _selectedChatIds.remove(chatId);
            } else {
              _selectedChatIds.add(chatId);
            }
          });
        } else {
          setState(() {
            _selectedChatIds.clear();
          });
          // Zera o contador de mensagens não lidas
          await FirebaseFirestore.instance
              .collection('whatsappChats')
              .doc(chatId)
              .set({'unreadCount': 0}, SetOptions(merge: true));
          if (isDesktop) {
            setState(() {
              _selectedChatId = chatId;
              _selectedChatName = name;
            });
          } else {
            Navigator.push(
              context,
              MaterialPageRoute(
                builder: (_) => ChatDetail(
                  chatId: chatId,
                  chatName: name,
                  contactPhoto: contactPhoto ?? '',
                ),
              ),
            );
          }
        }
      },
      child: Container(
        color: isSelected
            ? Colors.blueGrey.shade700
            : Theme.of(context).colorScheme.secondary,
        child: ListTile(
          leading: CircleAvatar(
            radius: 25,
            backgroundColor: Theme.of(context).colorScheme.inverseSurface,
            backgroundImage: (contactPhoto != null && contactPhoto.isNotEmpty)
                ? NetworkImage(contactPhoto)
                : null,
            child: (contactPhoto == null || contactPhoto.isEmpty)
                ? Icon(
              Icons.person,
              color: Theme.of(context).colorScheme.outline,
              size: 30,
            )
                : null,
          ),
          title: Padding(
            padding: EdgeInsets.zero,
            child: Text(
              name,
              style: TextStyle(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: Theme.of(context).colorScheme.onSecondary,
              ),
            ),
          ),
          subtitle: Padding(
            padding: const EdgeInsets.only(top: 5),
            child: Row(
              children: [
                if (messageIcon != null) ...[
                  Icon(
                    messageIcon,
                    size: 16,
                    color: Theme.of(context)
                        .colorScheme
                        .onSecondary
                        .withOpacity(0.6),
                  ),
                  const SizedBox(width: 4),
                ],
                Expanded(
                  child: Text(
                    displayLastMessage,
                    style: TextStyle(
                      fontSize: 15,
                      color: Theme.of(context)
                          .colorScheme
                          .onSecondary
                          .withOpacity(0.6),
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
          ),
          trailing: Column(
            crossAxisAlignment: CrossAxisAlignment.end,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              Expanded(
                child: Padding(
                  padding: isDesktop
                      ? const EdgeInsets.only(top: 0)
                      : const EdgeInsets.only(top: 10),
                  child: Text(
                    lastMessageTime,
                    style: TextStyle(
                      fontSize: 13,
                      color: Theme.of(context).colorScheme.onSecondary,
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 6),
              if (unreadCount > 0)
                Container(
                  padding: const EdgeInsets.all(6),
                  decoration: BoxDecoration(
                    color: Theme.of(context).colorScheme.tertiary,
                    shape: BoxShape.circle,
                  ),
                  child: Text(
                    unreadCount.toString(),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.onSecondary,
                      fontWeight: FontWeight.bold,
                      fontSize: 12,
                    ),
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

