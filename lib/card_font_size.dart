/// Card text sizes relative to the original (medium) typography.
enum CardFontSize {
  small('Small', 0.85),
  medium('Medium', 1.0),
  large('Large', 1.15),
  extraLarge('Extra large', 1.3);

  const CardFontSize(this.label, this.scale);
  final String label;
  final double scale;
}
