import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../state/settings_state.dart';

/// DeiviCel: página de conta/provedor da nossa versão. Não há login DeepSeek,
/// nem link para platform.deepseek.com, nem chave da API oficial: o app usa o
/// OpenCode Go (DeepSeek V4.1 Flash) e o harness DeiviCel.
class AccountPage extends ConsumerWidget {
  const AccountPage({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final settings = ref.watch(settingsProvider);
    final hasKey = settings.apiKey.trim().isNotEmpty;
    return Scaffold(
      appBar: AppBar(title: const Text('DeiviCel · OpenCode Go')),
      body: ListView(
        padding: const EdgeInsets.symmetric(vertical: 8),
        children: [
          const ListTile(
            leading: Icon(Icons.hub_outlined),
            title: Text('Provedor: OpenCode Go'),
            subtitle: Text('DeepSeek V4.1 Flash 1214 · opencode.ai/inference/go'),
          ),
          ListTile(
            leading: Icon(hasKey ? Icons.vpn_key_outlined : Icons.key_off_outlined),
            title: Text(hasKey ? 'Chave do OpenCode Go configurada' : 'Chave do OpenCode Go não configurada'),
            subtitle: const Text(
              'Guardada no armazenamento seguro do aparelho. Nenhuma chamada direta à API da DeepSeek.',
            ),
          ),
          const ListTile(
            leading: Icon(Icons.search_outlined),
            title: Text('Busca e MCPs DeiviCel'),
            subtitle: Text('Conexão com o motor de busca e os MCPs do harness em adaptação.'),
          ),
        ],
      ),
    );
  }
}
