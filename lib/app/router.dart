import 'package:go_router/go_router.dart';

import '../features/dev_gallery/gallery_screen.dart';

// Milestone 3 replaces '/' with the pack list and moves the gallery to a dev route.
final GoRouter appRouter = GoRouter(
  routes: [
    GoRoute(
      path: '/',
      name: 'gallery',
      builder: (context, state) => const GalleryScreen(),
    ),
  ],
);
