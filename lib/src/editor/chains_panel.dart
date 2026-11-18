import 'package:flutter/material.dart';
import 'package:just_editor_core/kit.dart';
import 'package:just_game_engine/just_game_engine.dart';
import 'package:just_signals/just_signals.dart';

import '../session/session.dart';
import 'rig_look.dart';

/// A rig's chains: named runs of bones — a tail, a wing, a leg — that
/// clips move between rigs by, chain to chain of the same name. Each with
/// its name, first and last bone, and whether IK keeps its end where the
/// source's is.
class ChainsPanel extends StatelessWidget {
  /// The chains of the rig [session] edits.
  const ChainsPanel({super.key, required this.session});

  /// What is edited.
  final RigSession session;

  @override
  Widget build(BuildContext context) {
    final s = session;
    final chains = s.rig.value.chains;
    final names = s.skeleton.value?.boneNames ?? const <String>[];
    return ListView(
      padding: const EdgeInsets.only(bottom: 12),
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 10, 12, 0),
          child: Text(
            'Named runs of bones. A clip made for another rig plays on this '
            'one chain to chain, by name, where the two are not both '
            'humanoid; a humanoid\'s tail goes by its chain too.',
            style: rigHintStyle,
          ),
        ),
        Padding(
          padding: const EdgeInsets.fromLTRB(12, 8, 12, 4),
          child: Row(
            children: [
              EditorButton(
                label: 'Add chain',
                icon: Icons.add_rounded,
                onPressed: s.skeleton.value == null ? null : s.addChain,
              ),
              const SizedBox(width: 8),
              Expanded(
                child: SignalConsumer(
                  signals: [s.selected],
                  builder: (context, _) {
                    final picked = s.selected.value;
                    return Text(
                      picked == null
                          ? 'from the top bone'
                          : 'from $picked down',
                      overflow: TextOverflow.ellipsis,
                      style: rigHintStyle,
                    );
                  },
                ),
              ),
            ],
          ),
        ),
        if (chains.isEmpty)
          Padding(
            padding: const EdgeInsets.fromLTRB(12, 8, 12, 0),
            child: Text('No chains yet.', style: rigHintStyle),
          ),
        for (var i = 0; i < chains.length; i++)
          _ChainCard(
            key: ValueKey('chain $i'),
            chain: chains[i],
            bones: names,
            ends: s.endsOf(chains[i].start),
            onChanged: (c) => s.setChain(i, c),
            onRemove: () => s.removeChain(i),
          ),
      ],
    );
  }
}

class _ChainCard extends StatelessWidget {
  const _ChainCard({
    super.key,
    required this.chain,
    required this.bones,
    required this.ends,
    required this.onChanged,
    required this.onRemove,
  });

  final RigChain chain;
  final List<String> bones, ends;
  final ValueChanged<RigChain> onChanged;
  final VoidCallback onRemove;

  @override
  Widget build(BuildContext context) => Container(
    margin: const EdgeInsets.fromLTRB(10, 8, 10, 0),
    padding: const EdgeInsets.fromLTRB(10, 8, 6, 4),
    decoration: BoxDecoration(
      color: EditorTheme.panelRaised,
      borderRadius: BorderRadius.circular(6),
      border: Border.all(color: EditorTheme.border),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        rigLabelled(
          'Name',
          SizedBox(
            height: 26,
            child: CommitTextField(
              value: chain.name,
              accept: (t) => t.trim().isNotEmpty,
              onCommit: (t) => onChanged(chain.copyWith(name: t.trim())),
              style: rigBodyStyle,
              decoration: editorFieldDecoration(
                hint: 'tail',
                contentPadding: const EdgeInsets.symmetric(
                  horizontal: 6,
                  vertical: 6,
                ),
              ),
            ),
          ),
        ),
        rigLabelled(
          'First bone',
          RigChoice<String>(
            value: chain.start,
            options: {'', ...bones, chain.start}.toList(),
            label: (n) => n.isEmpty ? '—' : n,
            onChanged: (n) => onChanged(chain.copyWith(start: n)),
          ),
        ),
        rigLabelled(
          'Last bone',
          RigChoice<String>(
            value: chain.end,
            options: {'', ...ends, chain.end}.toList(),
            label: (n) => n.isEmpty ? '—' : n,
            onChanged: (n) => onChanged(chain.copyWith(end: n)),
          ),
          tooltip: 'At or below the first bone.',
        ),
        Row(
          children: [
            EditorToggle(
              value: chain.ik,
              label: 'IK on its end',
              onChanged: (v) => onChanged(chain.copyWith(ik: v)),
            ),
            const SizedBox(width: 6),
            Expanded(
              child: Tooltip(
                message:
                    "Once a clip's turns are copied, move the chain's end "
                    "to where the source's is, scaled as the body is: feet "
                    'that stay planted on legs of other lengths.',
                child: Text('IK on its end', style: rigLabelStyle),
              ),
            ),
            EditorIconButton(
              icon: Icons.delete_outline_rounded,
              tooltip: 'Remove the chain',
              onTap: onRemove,
              size: 22,
              iconSize: 14,
            ),
          ],
        ),
      ],
    ),
  );
}
