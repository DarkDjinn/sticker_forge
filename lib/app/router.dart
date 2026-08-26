/// App navigation. Route names are referenced by screens via
/// context.goNamed / pushNamed — keep names stable.
library;

import 'package:go_router/go_router.dart';

import '../features/dev_gallery/gallery_screen.dart';
import '../features/packs/pack_detail_screen.dart';
import '../features/packs/pack_list_screen.dart';
import '../features/packs/pack_metadata_screen.dart';

final GoRouter appRouter = GoRouter(
  routes: [
    GoRoute(
      path: '/',
      name: 'packs',
      builder: (context, state) => const PackListScreen(),
    ),
    GoRoute(
      path: '/pack/new',
      name: 'packCreate',
      builder: (context, state) => const PackMetadataScreen(),
    ),
    GoRoute(
      path: '/pack/:id',
      name: 'packDetail',
      builder: (context, state) =>
          PackDetailScreen(packIdentifier: state.pathParameters['id']!),
    ),
    GoRoute(
      path: '/pack/:id/edit',
      name: 'packEdit',
      builder: (context, state) =>
          PackMetadataScreen(packIdentifier: state.pathParameters['id']!),
    ),
    // Dev-only component gallery; not linked from any user-facing flow.
    GoRoute(
      path: '/dev/gallery',
      name: 'gallery',
      builder: (context, state) => const GalleryScreen(),
    ),
  ],
);
