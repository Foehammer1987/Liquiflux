import 'package:console_core/console_core.dart';
import 'package:test/test.dart';

void main() {
  const movie = TitleDetail(kind: TitleKind.movie, title: 'Up & Away', tmdbId: 12, imdbId: 'tt0000012');
  const show = TitleDetail(kind: TitleKind.show, title: 'Show', tmdbId: 34);
  const episode = TitleDetail(kind: TitleKind.episode, title: 'Show', tmdbId: 99);

  test('score links', () {
    expect(scoreUrl(movie, const Score(ScoreSource.imdb, '7.9')), 'https://www.imdb.com/title/tt0000012/');
    expect(scoreUrl(movie, const Score(ScoreSource.tmdb, '76%')), 'https://www.themoviedb.org/movie/12');
    expect(scoreUrl(show, const Score(ScoreSource.tmdb, '76%')), 'https://www.themoviedb.org/tv/34');
    expect(scoreUrl(show, const Score(ScoreSource.imdb, '7.9')), isNull);
    expect(scoreUrl(episode, const Score(ScoreSource.tmdb, '76%')), isNull);
    expect(scoreUrl(movie, const Score(ScoreSource.rtCritic, '94%')), 'https://www.rottentomatoes.com/search?search=Up+%26+Away');
    expect(scoreUrl(movie, const Score(ScoreSource.audience, '9.4')), isNull);
  });
}
