import 'dart:ui';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/router/route_names.dart';

const String kHasSeenOnboardingKey = 'has_seen_onboarding';

/// `null` = not loaded yet; `false` = first launch; `true` = completed.
final hasSeenOnboardingProvider = StateProvider<bool?>((ref) => null);

class _OnboardingSlide {
  final String title;
  final String subtitle;
  final IconData icon;
  final String imagePath;
  final Color color;

  const _OnboardingSlide({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.imagePath,
    required this.color,
  });
}

class OnboardingScreen extends ConsumerStatefulWidget {
  final VoidCallback? onFinish;

  const OnboardingScreen({super.key, this.onFinish});

  @override
  ConsumerState<OnboardingScreen> createState() => _OnboardingScreenState();
}

class _OnboardingScreenState extends ConsumerState<OnboardingScreen> {
  final PageController _pageController = PageController();
  int _currentPage = 0;
  bool _isCompleting = false;

  static const List<_OnboardingSlide> _pages = [
    _OnboardingSlide(
      title: 'Стабильный доход\nпо вашему графику',
      subtitle: 'Принимайте заказы на уборку, ремонт, курьерскую доставку или вывоз мусора в удобное для вас время рядом с домом.',
      icon: Icons.access_alarm_outlined,
      imagePath: 'assets/images/onboarding_1.webp',
      color: Color(0xFF3B82F6),
    ),
    _OnboardingSlide(
      title: 'Быстрый старт и\nчестные выплаты',
      subtitle: 'Заполните анкету за 5 минут, выберите свои категории услуг и получайте оплату за каждый выполненный заказ.',
      icon: Icons.account_balance_wallet_rounded,
      imagePath: 'assets/images/onboarding_2.webp',
      color: Color(0xFF10B981),
    ),
  ];

  Future<void> _completeOnboarding() async {
    if (_isCompleting) return;
    setState(() => _isCompleting = true);

    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool(kHasSeenOnboardingKey, true);
    } catch (_) {
      // Never trap the user on onboarding if local storage throws
    }

    // Update Riverpod synchronously so GoRouter allows AppRoutes.home immediately
    ref.read(hasSeenOnboardingProvider.notifier).state = true;

    if (!mounted) return;

    if (widget.onFinish != null) {
      widget.onFinish!();
    } else {
      context.go(AppRoutes.home);
    }
  }

  Future<void> _onNext() async {
    if (_isCompleting) return;
    if (_currentPage == _pages.length - 1) {
      await _completeOnboarding();
    } else {
      await _pageController.nextPage(
        duration: const Duration(milliseconds: 450),
        curve: Curves.fastOutSlowIn,
      );
    }
  }

  @override
  void dispose() {
    _pageController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final bool isLastPage = _currentPage == _pages.length - 1;
    final padding = MediaQuery.paddingOf(context);

    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: const SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        statusBarIconBrightness: Brightness.light,
        statusBarBrightness: Brightness.dark,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarIconBrightness: Brightness.light,
      ),
      child: Scaffold(
        backgroundColor: const Color(0xFF0F172A),
        body: Stack(
          children: [
            // 1. Swipeable Background & Content (with parallax)
            PageView.builder(
              controller: _pageController,
              onPageChanged: (index) {
                setState(() => _currentPage = index);
              },
              itemCount: _pages.length,
              itemBuilder: (context, index) =>
                  _buildPageContent(index: index, slide: _pages[index]),
            ),

            // 2. Fixed Skip Button (Top Right)
            Positioned(
              top: padding.top + 16,
              right: 24,
              child: IgnorePointer(
                ignoring: isLastPage || _isCompleting,
                child: AnimatedOpacity(
                  opacity: isLastPage ? 0.0 : 1.0,
                  duration: const Duration(milliseconds: 250),
                  child: TextButton(
                    onPressed: _completeOnboarding,
                    child: const Text(
                      'Пропустить',
                      style: TextStyle(
                        color: Colors.white70,
                        fontWeight: FontWeight.w600,
                        fontSize: 16,
                      ),
                    ),
                  ),
                ),
              ),
            ),

            // 3. Fixed Bottom Section (Indicators & CTA Button)
            Positioned(
              bottom: 0,
              left: 0,
              right: 0,
              child: Padding(
                padding: EdgeInsets.only(
                  left: 32,
                  right: 32,
                  top: 24,
                  bottom: padding.bottom + 32,
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: List.generate(
                        _pages.length,
                        (index) => _buildDot(index),
                      ),
                    ),
                    const SizedBox(height: 32),
                    SizedBox(
                      width: double.infinity,
                      height: 56,
                      child: ElevatedButton(
                        onPressed: _isCompleting ? null : _onNext,
                        style: ElevatedButton.styleFrom(
                          backgroundColor: Colors.white,
                          foregroundColor: const Color(0xFF0F172A),
                          disabledBackgroundColor: Colors.white70,
                          elevation: 0,
                          shape: RoundedRectangleBorder(
                            borderRadius: BorderRadius.circular(16),
                          ),
                        ),
                        child: _isCompleting
                            ? const SizedBox(
                                width: 22,
                                height: 22,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.5,
                                  color: Color(0xFF0F172A),
                                ),
                              )
                            : Text(
                                isLastPage ? 'Начать зарабатывать' : 'Далее',
                                style: const TextStyle(
                                  fontSize: 18,
                                  fontWeight: FontWeight.bold,
                                ),
                              ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPageContent({
    required int index,
    required _OnboardingSlide slide,
  }) {
    final screenWidth = MediaQuery.sizeOf(context).width;

    return AnimatedBuilder(
      animation: _pageController,
      builder: (context, child) {
        double pageOffset = index.toDouble();
        if (_pageController.hasClients &&
            _pageController.position.haveDimensions) {
          pageOffset = _pageController.page ?? index.toDouble();
        }

        final double difference = (pageOffset - index).clamp(-1.0, 1.0);
        final double textOpacity = (1.0 - difference.abs()).clamp(0.0, 1.0);
        final double textTranslateY = difference.abs() * 50.0;
        final double imageTranslateX = difference * screenWidth * 0.3;

        return Stack(
          fit: StackFit.expand,
          children: [
            Transform.translate(
              offset: Offset(imageTranslateX, 0),
              child: Image.asset(
                slide.imagePath,
                fit: BoxFit.cover,
                errorBuilder: (context, error, stackTrace) =>
                    Container(color: slide.color),
              ),
            ),
            Container(color: slide.color.withValues(alpha: 0.35)),
            Container(
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                  colors: [
                    Colors.transparent,
                    const Color(0xFF0F172A).withValues(alpha: 0.5),
                    const Color(0xFF0F172A).withValues(alpha: 0.95),
                    const Color(0xFF0F172A),
                  ],
                  stops: const [0.0, 0.45, 0.75, 1.0],
                ),
              ),
            ),
            Opacity(
              opacity: textOpacity,
              child: Transform.translate(
                offset: Offset(0, textTranslateY),
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 32.0),
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.end,
                    children: [
                      ClipRRect(
                        borderRadius: BorderRadius.circular(100),
                        child: BackdropFilter(
                          filter: ImageFilter.blur(sigmaX: 10, sigmaY: 10),
                          child: Container(
                            width: 140,
                            height: 140,
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.15),
                              shape: BoxShape.circle,
                              border: Border.all(
                                color: Colors.white.withValues(alpha: 0.3),
                                width: 1.5,
                              ),
                            ),
                            child: Icon(
                              slide.icon,
                              size: 70,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(height: 48),
                      Text(
                        slide.title,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          fontSize: 32,
                          height: 1.15,
                          fontWeight: FontWeight.w900,
                          color: Colors.white,
                          letterSpacing: -0.5,
                        ),
                      ),
                      const SizedBox(height: 16),
                      Text(
                        slide.subtitle,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          fontSize: 16,
                          height: 1.5,
                          fontWeight: FontWeight.w400,
                          color: Colors.white.withValues(alpha: 0.8),
                        ),
                      ),
                      const SizedBox(height: 200),
                    ],
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }

  Widget _buildDot(int index) {
    return AnimatedContainer(
      duration: const Duration(milliseconds: 300),
      margin: const EdgeInsets.symmetric(horizontal: 4),
      height: 8,
      width: _currentPage == index ? 24 : 8,
      decoration: BoxDecoration(
        color: _currentPage == index
            ? Colors.white
            : Colors.white.withValues(alpha: 0.3),
        borderRadius: BorderRadius.circular(4),
      ),
    );
  }
}
