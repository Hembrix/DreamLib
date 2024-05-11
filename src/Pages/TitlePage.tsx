import { Link, useParams} from 'react-router-dom';
import { useGetTitleQuery } from '../components/services/GetTitle'; 

export const TitlePage: React.FC = () => {
    const { TitleSlug } = useParams<{ TitleSlug: string }>();
  const {data:titleDetails, isLoading} = useGetTitleQuery({TitleSlug});

  if (isLoading) {
    return <p>Загрузка...</p>;
  }

  return (
    <div className="Carousel-Recommendations">
      {titleDetails?.map(({ImageTitle, GenreID, rating, TitleName,TitleStatus }:{ImageTitle:string, GenreID:string, rating:string, TitleName:string,TitleStatus:string ;}, index) => (
          <div className="titlePage">
            <div className='title'>           
                 <img src={ImageTitle} alt="Обложка манги" className="titleImage" />
                 <Link to=''><span>Читать</span></Link>
                 <button><span>Добавить в закладки</span></button>
            </div>
            <div className='titleinfo'>
                <div>
                <p className="titleType">{GenreID}</p>
                <p className="titleName">{TitleName}</p>
                </div>
              <p className="titleRating">{rating}</p>
              <p className="titleStatus">{TitleStatus}</p>
            </div>
            <h1 className="titleTitle">{TitleName}</h1>
          </div>
      ))}
    </div>
  );
}
